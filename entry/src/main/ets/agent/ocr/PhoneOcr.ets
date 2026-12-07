/*
 * Unified HarmonyOS Screenshot Capture & On-Device CoreVision OCR (`PhoneOcr`).
 * Uses direct sandbox file transfer (zero base64 shell stdout overhead) and
 * single-pass downscaled NPU decoding with automatic coordinate mapping back to native screen pixels.
 */
import { textRecognition } from '@kit.CoreVisionKit';
import fs from '@ohos.file.fs';
import image from '@ohos.multimedia.image';
import hilog from '@ohos.hilog';
import { BridgeController } from '../../common/BridgeController';
import { AgentWorkspace } from '../tools/AgentWorkspace';
import { BashTool } from '../tools/BashTool';

const DOMAIN: number = 0x3202;
const TAG: string = 'PhoneOcr';
const OCR_MAX_DECODE_WIDTH: number = 960;

export interface OcrTextLine {
  text: string;
  left: number;
  top: number;
  right: number;
  bottom: number;
  cx: number;
  cy: number;
  confidence?: number;
}

export interface OcrRoiBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface OcrResult {
  ok: boolean;
  fullText: string;
  lines: OcrTextLine[];
  imageWidth: number;
  imageHeight: number;
  durationMs: number;
  roiBounds?: OcrRoiBounds;
  excludeBounds?: OcrRoiBounds[];
  excludedCount?: number;
  error?: string;
}

export class PhoneOcr {
  private static shellSingleQuote(value: string): string {
    return `'${value.replace(/'/g, "'\\''")}'`;
  }

  private static ensureCapDir(): string {
    const ws = AgentWorkspace.getInstance();
    const capDir = `${ws.getWorkspaceRoot()}/.tmp/ui_caps`;
    ws.ensureDir(capDir);
    return capDir;
  }

  /**
   * Captures current live screen directly into an app-sandbox JPEG file without base64 stdout overhead.
   * Uses /data/local/tmp staging because render_service does not mount /mnt/debug.
   */
  static async captureScreenToSandbox(prefix: string = 'ocr'): Promise<string> {
    const capDir = PhoneOcr.ensureCapDir();
    const stamp = `${Date.now()}_${Math.floor(Math.random() * 10000)}`;
    const sandboxPath = `${capDir}/${prefix}_${stamp}.jpeg`;
    const tmpLocal = `/data/local/tmp/_swai_${prefix}_${stamp}.jpeg`;
    const qSandbox = PhoneOcr.shellSingleQuote(sandboxPath);
    const qTmp = PhoneOcr.shellSingleQuote(tmpLocal);

    const rawCmd =
      `rm -f ${qSandbox} ${qTmp} && ` +
      `((snapshot_display -f ${qTmp} >/dev/null 2>&1 && [ -s ${qTmp} ]) || ` +
      `(uitest screenCap -p ${qTmp} >/dev/null 2>&1 && [ -s ${qTmp} ])) && ` +
      `cp ${qTmp} ${qSandbox} && chmod 666 ${qSandbox} 2>/dev/null; rm -f ${qTmp}; [ -s ${qSandbox} ]`;

    const cmd = BashTool.rewriteCommandForShell(rawCmd);
    const res = await BridgeController.getInstance().exec(cmd, '', 10);
    if (!res.ok) {
      throw new Error(res.error.length > 0 ? res.error : `Screen capture failed (exit ${res.exitCode})`);
    }
    try {
      if (!fs.accessSync(sandboxPath)) {
        throw new Error('Captured screenshot file not found in sandbox');
      }
    } catch (e) {
      throw new Error(`Captured screenshot unreadable: ${e}`);
    }
    return sandboxPath;
  }

  /**
   * Runs CoreVisionKit NPU text recognition on a PixelMap.
   */
  static async recognizePixelMap(pixelMap: image.PixelMap): Promise<OcrResult> {
    const startTime = Date.now();
    try {
      const imgInfo = await pixelMap.getImageInfo();
      const w = imgInfo.size.width;
      const h = imgInfo.size.height;
      const visionInfo: textRecognition.VisionInfo = { pixelMap: pixelMap };
      const res: textRecognition.TextRecognitionResult = await textRecognition.recognizeText(visionInfo);
      const lines: OcrTextLine[] = [];

      if (res && Array.isArray(res.blocks)) {
        for (let b = 0; b < res.blocks.length; b++) {
          const block = res.blocks[b];
          if (!block || !Array.isArray(block.lines)) {
            continue;
          }
          for (let l = 0; l < block.lines.length; l++) {
            const line = block.lines[l];
            const rawVal = (line.value ?? '').trim();
            if (rawVal.length === 0) {
              continue;
            }
            let left = 0;
            let top = 0;
            let right = 0;
            let bottom = 0;
            if (Array.isArray(line.cornerPoints) && line.cornerPoints.length > 0) {
              left = line.cornerPoints[0].x;
              top = line.cornerPoints[0].y;
              right = left;
              bottom = top;
              for (let p = 1; p < line.cornerPoints.length; p++) {
                const pt = line.cornerPoints[p];
                if (pt.x < left) left = pt.x;
                if (pt.x > right) right = pt.x;
                if (pt.y < top) top = pt.y;
                if (pt.y > bottom) bottom = pt.y;
              }
            }
            lines.push({
              text: rawVal,
              left: Math.round(left),
              top: Math.round(top),
              right: Math.round(right),
              bottom: Math.round(bottom),
              cx: Math.round((left + right) / 2),
              cy: Math.round((top + bottom) / 2)
            });
          }
        }
      }

      return {
        ok: true,
        fullText: res ? (res.value ?? '') : '',
        lines: lines,
        imageWidth: w,
        imageHeight: h,
        durationMs: Date.now() - startTime
      };
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'recognizePixelMap error: %{public}s', `${err}`);
      return {
        ok: false,
        fullText: '',
        lines: [],
        imageWidth: 0,
        imageHeight: 0,
        durationMs: Date.now() - startTime,
        error: `OCR recognition failed: ${err}`
      };
    }
  }

  private static isLineInExcludedRect(line: OcrTextLine, rect: OcrRoiBounds, pad: number): boolean {
    const exLeft = rect.left - pad;
    const exTop = rect.top - pad;
    const exRight = rect.right + pad;
    const exBottom = rect.bottom + pad;
    if (line.cx >= exLeft && line.cx <= exRight && line.cy >= exTop && line.cy <= exBottom) {
      return true;
    }
    const interW = Math.min(line.right, exRight) - Math.max(line.left, exLeft);
    const interH = Math.min(line.bottom, exBottom) - Math.max(line.top, exTop);
    if (interW <= 0 || interH <= 0) {
      return false;
    }
    const lineArea = Math.max(1, (line.right - line.left) * (line.bottom - line.top));
    return (interW * interH) / lineArea >= 0.35;
  }

  /**
   * Captures the live screen directly to sandbox, decodes once at optimal NPU resolution,
   * runs CoreVision OCR, and maps bounding boxes back to native display coordinates.
   */
  static async recognizeScreen(
    roiBounds?: OcrRoiBounds,
    excludeBounds?: OcrRoiBounds[],
    maxDecodeWidth: number = OCR_MAX_DECODE_WIDTH
  ): Promise<OcrResult> {
    const startTime = Date.now();
    let capPath = '';
    let opened: fs.File | undefined = undefined;
    let imgSource: image.ImageSource | undefined = undefined;
    let pixelMap: image.PixelMap | undefined = undefined;

    try {
      capPath = await PhoneOcr.captureScreenToSandbox('ocr');
      opened = fs.openSync(capPath, fs.OpenMode.READ_ONLY);
      imgSource = image.createImageSource(opened.fd);
      const origInfo = await imgSource.getImageInfo();
      const origW = Math.max(1, origInfo.size.width);
      const origH = Math.max(1, origInfo.size.height);

      const decW = Math.min(maxDecodeWidth, origW);
      const decH = Math.max(1, Math.round(origH * (decW / origW)));
      pixelMap = await imgSource.createPixelMap({
        index: 0,
        desiredSize: { width: decW, height: decH }
      });

      const pmInfo = await pixelMap.getImageInfo();
      const scaleX = origW / Math.max(1, pmInfo.size.width);
      const scaleY = origH / Math.max(1, pmInfo.size.height);
      const rawRes = await PhoneOcr.recognizePixelMap(pixelMap);
      if (!rawRes.ok) {
        return rawRes;
      }

      const mapped: OcrTextLine[] = [];
      let excludedCount = 0;
      const pad = 8;
      for (let i = 0; i < rawRes.lines.length; i++) {
        const rl = rawRes.lines[i];
        const line: OcrTextLine = {
          text: rl.text,
          left: Math.round(rl.left * scaleX),
          top: Math.round(rl.top * scaleY),
          right: Math.round(rl.right * scaleX),
          bottom: Math.round(rl.bottom * scaleY),
          cx: Math.round(rl.cx * scaleX),
          cy: Math.round(rl.cy * scaleY)
        };
        if (roiBounds) {
          if (line.cx < roiBounds.left - pad || line.cx > roiBounds.right + pad ||
            line.cy < roiBounds.top - pad || line.cy > roiBounds.bottom + pad) {
            continue;
          }
        }
        if (excludeBounds && excludeBounds.length > 0) {
          let blocked = false;
          for (let j = 0; j < excludeBounds.length; j++) {
            if (PhoneOcr.isLineInExcludedRect(line, excludeBounds[j], 12)) {
              blocked = true;
              break;
            }
          }
          if (blocked) {
            excludedCount++;
            continue;
          }
        }
        mapped.push(line);
      }

      return {
        ok: true,
        fullText: mapped.map((l: OcrTextLine) => l.text).join('\n'),
        lines: mapped,
        imageWidth: origW,
        imageHeight: origH,
        durationMs: Date.now() - startTime,
        roiBounds: roiBounds,
        excludeBounds: excludeBounds,
        excludedCount: excludedCount
      };
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'recognizeScreen exception: %{public}s', `${err}`);
      return {
        ok: false,
        fullText: '',
        lines: [],
        imageWidth: 0,
        imageHeight: 0,
        durationMs: Date.now() - startTime,
        error: `recognizeScreen error: ${err}`
      };
    } finally {
      if (pixelMap) {
        try { await pixelMap.release(); } catch (_e) {}
      }
      if (imgSource) {
        try { await imgSource.release(); } catch (_e) {}
      }
      if (opened) {
        try { fs.closeSync(opened); } catch (_e) {}
      }
      if (capPath.length > 0) {
        try { fs.unlinkSync(capPath); } catch (_e) {}
      }
    }
  }

  static formatSummary(result: OcrResult, maxLines: number = 60): string {
    if (!result.ok) {
      return `[OCR Error]: ${result.error ?? 'Unknown error'}`;
    }
    const roiText = result.roiBounds
      ? ` ROI=[${result.roiBounds.left},${result.roiBounds.top}][${result.roiBounds.right},${result.roiBounds.bottom}]`
      : '';
    const exclText = result.excludedCount && result.excludedCount > 0
      ? ` (excluded ${result.excludedCount} overlay lines)`
      : '';
    const header = `[OCR] ${result.imageWidth}x${result.imageHeight}${roiText} | ${result.lines.length} lines${exclText} (${result.durationMs}ms):`;
    if (result.lines.length === 0) {
      return `${header}\n(No readable text detected on screen)`;
    }
    const out: string[] = [header];
    const cap = Math.min(result.lines.length, maxLines);
    for (let i = 0; i < cap; i++) {
      const l = result.lines[i];
      out.push(`@ocr${i} "${l.text}" center=(${l.cx},${l.cy}) bounds=[${l.left},${l.top}][${l.right},${l.bottom}]`);
    }
    if (result.lines.length > cap) {
      out.push(`... (+${result.lines.length - cap} more text lines)`);
    }
    return out.join('\n');
  }
}
