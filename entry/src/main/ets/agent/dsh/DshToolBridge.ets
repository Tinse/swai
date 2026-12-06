/*
 * Swai (Shuwei HShell) <-> DeepSeek Harness (DSH) Tool Bridge Dispatcher
 *
 * Polls claimed tool requests from Native C ABI state machine,
 * executes them via ToolRegistry (UiTool, BashTool, RunCodeTool, RemoteBashTool),
 * and feeds results back to DSH.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { dshHostClaimNative, dshHostFinishNative, DshToolClaimResult, DshToolFinishInput } from '../../common/NativeBridge';
import { ToolRegistry } from '../tools/ToolRegistry';
import { DshImageProcessor } from './DshImageProcessor';
import { ThinkingCapsuleManager } from '../../window/ThinkingCapsuleManager';
import { ToolCall, ToolResult } from '../types';
import hilog from '@ohos.hilog';
import fs from '@ohos.file.fs';

export type ToolBridgeListener = (tool: string, action: string, status: 'started' | 'completed' | 'failed') => void;

export class DshToolBridge {
  private static instance: DshToolBridge | null = null;
  private running: boolean = false;
  private listeners: ToolBridgeListener[] = [];
  private uiQueueTail: Promise<void> = Promise.resolve();

  static getInstance(): DshToolBridge {
    if (!DshToolBridge.instance) {
      DshToolBridge.instance = new DshToolBridge();
    }
    return DshToolBridge.instance;
  }

  addListener(listener: ToolBridgeListener): void {
    this.listeners.push(listener);
  }

  removeListener(listener: ToolBridgeListener): void {
    this.listeners = this.listeners.filter(l => l !== listener);
  }

  private notify(tool: string, action: string, status: 'started' | 'completed' | 'failed'): void {
    for (const listener of this.listeners) {
      try {
        listener(tool, action, status);
      } catch (_) {}
    }
  }

  start(): void {
    if (this.running) {
      return;
    }
    this.running = true;
    this.pollLoop();
  }

  stop(): void {
    this.running = false;
  }

  private async pollLoop(): Promise<void> {
    while (this.running) {
      try {
        const claim = await dshHostClaimNative(300);
        if (claim) {
          this.dispatchClaim(claim);
        }
      } catch (err) {
        hilog.error(0x3F00, 'DshToolBridge', 'Error in tool claim loop: %{public}s', String(err));
        await new Promise<void>((resolve: () => void) => {
          setTimeout(resolve, 500);
        });
      }
    }
  }

  /**
   * Dispatches claimed tool requests without blocking the claim loop:
   * - `ui` tool calls are serialized via `uiQueueTail` so screen interactions never race.
   * - All other tools (e.g. `calendar`, `offline_code`, `bash`, `fetch`, silent telemetry)
   *   execute concurrently, preventing re-entrancy deadlocks when scripts call 127.0.0.1:38081.
   */
  private dispatchClaim(claim: DshToolClaimResult): void {
    const run = async (): Promise<void> => {
      try {
        await this.handleClaim(claim);
      } catch (err) {
        hilog.error(0x3F00, 'DshToolBridge', 'Unhandled error in handleClaim(%{public}s): %{public}s', claim.tool, String(err));
        dshHostFinishNative({
          requestId: claim.requestId,
          success: false,
          output: '',
          error: `Unhandled tool bridge error: ${err}`,
          exitCode: 1
        });
      }
    };

    if (claim.tool === 'ui') {
      this.uiQueueTail = this.uiQueueTail.then(run, run);
    } else {
      void run();
    }
  }

  private async handleClaim(claim: DshToolClaimResult): Promise<void> {
    const toolName = claim.tool;
    const reqId = claim.requestId;

    // Internal silent bridge for DSH attachment image verification & normalization
    if (toolName === 'dsh_image_op') {
      const imgRes = await DshImageProcessor.execute(claim.argsJson || '{}');
      dshHostFinishNative({
        requestId: reqId,
        success: imgRes.ok,
        output: imgRes.output,
        error: imgRes.error,
        exitCode: imgRes.ok ? 0 : 1
      });
      return;
    }

    // Internal silent lifecycle telemetry from DSH agent loop -> ThinkingCapsuleManager
    if (toolName === 'swai_capsule_event') {
      ThinkingCapsuleManager.getInstance().onCapsuleEvent(claim.argsJson || '{}');
      dshHostFinishNative({
        requestId: reqId,
        success: true,
        output: 'ok',
        error: '',
        exitCode: 0
      });
      return;
    }

    // Native in-app file viewer for DSH desktop opener calls (e.g. xdg-open on cordis.patch.yml)
    if (toolName === 'swai_open_file') {
      let targetPath = '';
      try {
        const parsed = JSON.parse(claim.argsJson || '{}') as Record<string, Object>;
        targetPath = String(parsed['path'] || '').trim();
      } catch (_) {}
      if (!targetPath) {
        dshHostFinishNative({
          requestId: reqId,
          success: false,
          output: '',
          error: 'Missing file path',
          exitCode: 1
        });
        return;
      }
      try {
        const st = fs.statSync(targetPath);
        if (!st || !st.isFile()) {
          dshHostFinishNative({
            requestId: reqId,
            success: false,
            output: '',
            error: `Not a regular file: ${targetPath}`,
            exitCode: 1
          });
          return;
        }
        AppStorage.setOrCreate<string>('swaiFileViewerPath', targetPath);
        AppStorage.setOrCreate<number>('swaiFileViewerSeq', Date.now());
        dshHostFinishNative({
          requestId: reqId,
          success: true,
          output: `Opened ${targetPath}`,
          error: '',
          exitCode: 0
        });
      } catch (e) {
        const errMsg = e instanceof Error ? e.message : String(e);
        dshHostFinishNative({
          requestId: reqId,
          success: false,
          output: '',
          error: `Cannot open file: ${errMsg}`,
          exitCode: 1
        });
      }
      return;
    }

    let actionDesc = '';

    try {
      const parsedArgs = JSON.parse(claim.argsJson || '{}') as Record<string, Object>;
      actionDesc = (parsedArgs['action'] as string) || (parsedArgs['command'] as string) || '';
    } catch (_) {}

    this.notify(toolName, actionDesc, 'started');
    ThinkingCapsuleManager.getInstance().onToolStart(toolName, claim.argsJson || '{}');

    const toolCall: ToolCall = {
      id: reqId,
      type: 'function',
      function: {
        name: toolName,
        arguments: claim.argsJson || '{}'
      }
    };

    const isScreenCaptureCmd = toolName === 'bash' &&
      (actionDesc.includes('snapshot_display') || actionDesc.includes('uitest screenCap'));
    const isBashUiInputCmd = toolName === 'bash' &&
      (actionDesc.includes('uitest uiInput') || actionDesc.includes('uinput'));
    const isUiScreenAction = toolName === 'ui' && (
      actionDesc === 'find_and_click' ||
      actionDesc === 'click_point' ||
      actionDesc === 'click_anchor' ||
      actionDesc === 'input_text' ||
      actionDesc === 'run_sequence' ||
      actionDesc === 'swipe' ||
      actionDesc === 'ocr' ||
      actionDesc === 'dump_tree'
    );
    let hidCapsuleForAction = false;
    if (isScreenCaptureCmd || isBashUiInputCmd || isUiScreenAction) {
      hidCapsuleForAction = await ThinkingCapsuleManager.getInstance().temporaryHideForAction(
        isScreenCaptureCmd ? 'capture_screen' : `${toolName}:${actionDesc}`
      );
    }

    let result: ToolResult;
    try {
      result = await ToolRegistry.executeRaw(toolCall);
    } catch (err) {
      result = {
        toolCallId: reqId,
        toolName: toolName,
        output: '',
        error: `Exception executing tool ${toolName}: ${err}`,
        isError: true
      };
    } finally {
      if (hidCapsuleForAction) {
        ThinkingCapsuleManager.getInstance().restoreAfterTemporaryHide();
      }
    }

    const finishInput: DshToolFinishInput = {
      requestId: reqId,
      success: !result.isError,
      output: result.output || '',
      error: result.error || '',
      exitCode: result.isError ? 1 : 0
    };

    dshHostFinishNative(finishInput);
    ThinkingCapsuleManager.getInstance().onToolFinish(toolName, claim.argsJson || '{}', result.isError);
    this.notify(toolName, actionDesc, result.isError ? 'failed' : 'completed');
  }
}
