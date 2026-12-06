/**
 * Swai Jev (Volcengine Ark System One) Fast UI Decision Plugin for DeepSeek Harness (DSH)
 *
 * Accelerates HarmonyOS UI automation via System 1 / System 2 dual-loop architecture:
 * - Reuses DSH's native `@deepseek-ai/dsh-settings` Config schema (auto-renders in DSH Settings with secret redaction).
 * - Zero overhead when disabled or unconfigured (falls back cleanly to default DSH pipeline).
 * - Sends multimodal `state` (UI hierarchy text + live screen capture image) to Volcengine System One API
 *   (`POST /api/v1/systemone` with `ark-beta-systemone-api: true`) for low-latency structured decisions.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import z from '@deepseek-ai/schemastery';
import { defineTool } from '@deepseek-ai/dsh-tools';
import { dispatchSwaiTool } from './bridge-client.mjs';

export const name = 'swai-jev';
export const inject = ['tools', 'systemPrompt'];

export const Config = z.object({
  enabled: z.boolean().default(false).description('启用 Jev (火山方舟 System One) 多模态 UI 快速决策加速').volatile(),
  apiKey: z.string().role('secret').default('').description('火山方舟 Ark API Key（留空则尝试自动复用 DSH 已配置的火山方舟 Key）').volatile(),
  baseUrl: z.string().default('https://ark.cn-beijing.volces.com/api/v1/systemone').description('System One API 接口地址').volatile(),
  model: z.string().default('doubao-seed-2-1-lite-260915').description('System One 决策模型 ID').volatile(),
  includeScreenshot: z.boolean().default(true).description('决策时附带当前屏幕截图（文本 + 图片多模态输入）').volatile(),
  imageDetail: z.union(['low', 'high']).default('low').description('截图视觉精细度（low 更快，high 适合密集小字）').volatile(),
  minConfidence: z.number().min(0.5).max(0.99).default(0.8).description('自动执行最低置信度（低于此值退回主模型接管）').volatile(),
  maxSteps: z.natural().min(1).max(15).default(6).description('单次 ui_auto 最多自动执行步数').volatile(),
  timeoutMs: z.natural().min(2000).max(30000).default(12000).description('单次 System One 请求超时 (ms)').volatile()
});

const TEXT_OUTPUT_SCHEMA = {
  type: 'object',
  additionalProperties: false,
  properties: {
    text: { type: 'string', required: true }
  }
};

function renderTextOutput(_args, value) {
  return [{
    type: 'text',
    text: typeof value === 'string' ? value : (value?.text || JSON.stringify(value))
  }];
}

function shellSingleQuote(str) {
  return `'${String(str).replace(/'/g, "'\\''")}'`;
}

/**
 * Best-effort lookup of a Volcengine Ark API key already saved in DSH's own config/env
 * so users who configured Ark in DSH don't need to re-enter it.
 */
function findFallbackArkApiKey() {
  const envKey = (process.env.ARK_API_KEY || process.env.VOLCENGINE_ARK_API_KEY || '').trim();
  if (envKey.length > 0) {
    return envKey;
  }
  const dshHome = (process.env.DSH_HOME || (process.env.HOME ? path.join(process.env.HOME, '.dsh') : '')).trim();
  if (!dshHome) {
    return '';
  }
  const candidateFiles = [
    path.join(dshHome, 'dsh.yml'),
    path.join(dshHome, 'dsh.yaml'),
    path.join(dshHome, 'config.yml'),
    path.join(dshHome, 'config.yaml'),
    path.join(dshHome, 'settings.yml'),
    path.join(dshHome, 'settings.yaml')
  ];
  for (const filePath of candidateFiles) {
    try {
      if (!fs.existsSync(filePath)) continue;
      const content = fs.readFileSync(filePath, 'utf8');
      if (!/volces\.com|ark\.cn-|volcengine/i.test(content)) continue;
      const lines = content.split(/\r?\n/);
      for (let i = 0; i < lines.length; i++) {
        if (/volces\.com|ark\.cn-|volcengine/i.test(lines[i])) {
          const windowStart = Math.max(0, i - 8);
          const windowEnd = Math.min(lines.length, i + 12);
          for (let j = windowStart; j < windowEnd; j++) {
            const m = /apiKey\s*:\s*['"]?([A-Za-z0-9._-]{16,})['"]?/i.exec(lines[j]);
            if (m && m[1]) {
              return m[1].trim();
            }
          }
        }
      }
    } catch (_) {
      // ignore unreadable config files
    }
  }
  return '';
}

/**
 * Capture current HarmonyOS screen as a JPEG base64 Data URL for multimodal System One input.
 */
async function captureScreenDataUrl(signal) {
  const tempDir = path.join(os.tmpdir(), 'swai_jev_caps');
  await fsp.mkdir(tempDir, { recursive: true });
  const id = `${Date.now()}_${randomUUID().slice(0, 8)}`;
  const targetPath = path.join(tempDir, `jev_${id}.jpeg`);
  const tmpLocal = `/data/local/tmp/_swai_jev_${id}.jpeg`;
  const escapedTarget = shellSingleQuote(targetPath);
  const escapedTmp = shellSingleQuote(tmpLocal);

  const snapCmd = `rm -f ${escapedTarget} ${escapedTmp} && ((snapshot_display -f ${escapedTarget} >/dev/null 2>&1 && [ -s ${escapedTarget} ]) || (snapshot_display -f ${escapedTmp} >/dev/null 2>&1 && [ -s ${escapedTmp} ] && cp ${escapedTmp} ${escapedTarget})) && chmod 666 ${escapedTarget} 2>/dev/null; rm -f ${escapedTmp}; [ -s ${escapedTarget} ]`;

  try {
    const res = await dispatchSwaiTool('bash', { command: snapCmd, timeout_seconds: 8 }, 10000, { signal });
    if (!res?.ok) {
      return null;
    }
    const buf = await fsp.readFile(targetPath);
    if (!buf || buf.length === 0) {
      return null;
    }
    const isPng = buf.length >= 4 && buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4E && buf[3] === 0x47;
    const mime = isPng ? 'image/png' : 'image/jpeg';
    return `data:${mime};base64,${buf.toString('base64')}`;
  } catch (_) {
    return null;
  } finally {
    fsp.unlink(targetPath).catch(() => {});
  }
}

/**
 * Extract interactive @ref elements from UiTool dump_tree text output.
 */
function parseUiCandidates(treeText, maxItems = 35) {
  const candidates = [];
  const seen = new Set();
  const lines = String(treeText || '').split(/\r?\n/);
  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line) continue;
    const refMatch = /(@e\d+)\b/.exec(line);
    if (!refMatch) continue;
    const ref = refMatch[1];
    if (seen.has(ref)) continue;
    seen.add(ref);
    const desc = line.length > 120 ? `${line.slice(0, 117)}...` : line;
    candidates.push({ ref, desc });
    if (candidates.length >= maxItems) {
      break;
    }
  }
  return candidates;
}

/**
 * Call Volcengine Ark System One API with multimodal `state` (text + image).
 * Automatically handles both string `image_url` and `{ url }` object format if beta schema varies.
 */
async function callSystemOne({ baseUrl, apiKey, model, stateText, imageDataUrl, imageDetail, questions, timeoutMs, signal }) {
  const buildState = (useObjectImageUrl) => {
    const parts = [{ type: 'text', text: stateText }];
    if (imageDataUrl) {
      parts.push({
        type: 'image',
        image_url: useObjectImageUrl ? { url: imageDataUrl } : imageDataUrl,
        detail: imageDetail || 'low'
      });
    }
    return parts;
  };

  const doRequest = async (useObjectImageUrl) => {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    const onAbort = () => controller.abort();
    if (signal) {
      if (signal.aborted) {
        clearTimeout(timer);
        throw new Error('Aborted');
      }
      signal.addEventListener('abort', onAbort, { once: true });
    }
    try {
      const resp = await fetch(baseUrl, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${apiKey}`,
          'ark-beta-systemone-api': 'true'
        },
        body: JSON.stringify({
          model,
          state: buildState(useObjectImageUrl),
          questions
        }),
        signal: controller.signal
      });
      const text = await resp.text();
      let json = null;
      try {
        json = JSON.parse(text);
      } catch (_) {
        // non-JSON response
      }
      return { ok: resp.ok, status: resp.status, text, json };
    } finally {
      clearTimeout(timer);
      if (signal) {
        signal.removeEventListener('abort', onAbort);
      }
    }
  };

  let result = await doRequest(false);
  if (!result.ok && result.status === 400 && imageDataUrl && /image_url|object|url/i.test(result.text || '')) {
    result = await doRequest(true);
  }
  if (!result.ok) {
    throw new Error(`System One API HTTP ${result.status}: ${(result.text || '').slice(0, 300)}`);
  }
  if (!result.json || typeof result.json !== 'object') {
    throw new Error(`System One API returned non-JSON: ${(result.text || '').slice(0, 200)}`);
  }
  return result.json;
}

function extractNoulProb(answer) {
  if (!answer || typeof answer !== 'object') return 0;
  if (typeof answer.noul === 'number') return answer.noul;
  if (typeof answer.probability === 'number') return answer.probability;
  if (typeof answer.value === 'number') return answer.value;
  if (answer.probabilities && typeof answer.probabilities.true === 'number') return answer.probabilities.true;
  return 0;
}

function extractChoice(answer) {
  if (!answer || typeof answer !== 'object') {
    return { choice: '', confidence: 0, probabilities: {} };
  }
  const choice = String(answer.choice ?? answer.value ?? '');
  const probs = (answer.probabilities && typeof answer.probabilities === 'object') ? answer.probabilities : {};
  let confidence = typeof answer.confidence === 'number' ? answer.confidence : 0;
  if (confidence === 0 && choice && typeof probs[choice] === 'number') {
    confidence = probs[choice];
  }
  return { choice, confidence, probabilities: probs };
}

function resolveRuntimeConfig(rawConfig) {
  const enabled = Boolean(rawConfig?.enabled);
  const explicitKey = String(rawConfig?.apiKey || '').trim();
  const effectiveApiKey = explicitKey || findFallbackArkApiKey();
  return {
    enabled,
    apiKey: effectiveApiKey,
    baseUrl: String(rawConfig?.baseUrl || 'https://ark.cn-beijing.volces.com/api/v1/systemone').trim(),
    model: String(rawConfig?.model || 'doubao-seed-2-1-lite-260915').trim(),
    includeScreenshot: rawConfig?.includeScreenshot !== false,
    imageDetail: rawConfig?.imageDetail === 'high' ? 'high' : 'low',
    minConfidence: typeof rawConfig?.minConfidence === 'number' ? rawConfig.minConfidence : 0.8,
    maxSteps: typeof rawConfig?.maxSteps === 'number' ? rawConfig.maxSteps : 6,
    timeoutMs: typeof rawConfig?.timeoutMs === 'number' ? rawConfig.timeoutMs : 12000
  };
}

export function apply(ctx, rawConfig) {
  if (ctx.systemPrompt && typeof ctx.systemPrompt.section === 'function') {
    ctx.systemPrompt.section({
      name: 'tool:swai-jev-fast-ui-routing',
      order: 405,
      text: () => {
        const cfg = resolveRuntimeConfig(rawConfig);
        if (!cfg.enabled || !cfg.apiKey) {
          return '';
        }
        return [
          '# Jev (System One) Multimodal Fast UI Decision Engine (ENABLED)',
          '- You have `ui_auto` powered by Volcengine Ark System One multimodal decision model (text + live screenshot).',
          '- For routine multi-step HarmonyOS UI navigation/tapping/dismissing popups/form entry, prefer calling `ui_auto` with a clear sub-goal (and optional `input_text`) instead of calling `ui(dump_tree)` + `ui(find_and_click)` one turn at a time.',
          '- `ui_auto` runs a fast System-1 micro-loop and automatically hands back control with the latest UI tree whenever confidence is low or it chooses `handoff`.',
          '- You also have `jev_decide` for fast structured multimodal judgments (`noul` / `choice` / `score`).'
        ].join('\n');
      }
    });
  }

  // 1. Autonomous System-1 Multimodal UI Sub-Loop Tool
  ctx.tools.register(defineTool({
    name: 'ui_auto',
    description: 'Run a fast System-1 multimodal (UI tree + screenshot) micro-loop powered by Jev / Volcengine System One to execute a multi-step HarmonyOS UI sub-goal without slow main-model turns. Automatically stops and hands back control if confidence is low or `handoff` is selected.',
    parameters: {
      goal: { type: 'string', required: true, description: 'Clear sub-goal to accomplish on screen (e.g. "关闭广告弹窗并点击搜索框")' },
      input_text: { type: 'string', description: 'Optional text to enter once an input field is focused or selected' },
      auto_send: { type: 'boolean', description: 'Whether to submit/send after typing input_text' },
      max_steps: { type: 'number', description: 'Override max steps for this sub-goal (1-15)' },
      min_confidence: { type: 'number', description: 'Override confidence threshold (0.5-0.99)' },
      include_screenshot: { type: 'boolean', description: 'Whether to attach live screen capture for multimodal judgment (default true)' }
    },
    output: {
      schema: TEXT_OUTPUT_SCHEMA,
      render: renderTextOutput
    },
    async execute(args, exec) {
      const config = resolveRuntimeConfig(rawConfig);
      const effectiveApiKey = config.apiKey;
      if (!config.enabled || !effectiveApiKey) {
        return { text: '[ui_auto] Jev 快速决策未启用或未配置火山方舟 API Key，请改用默认 ui 工具逐步执行。' };
      }
      const goal = String(args?.goal || '').trim();
      if (!goal) {
        return { text: 'Error: goal is required for ui_auto.' };
      }
      const maxSteps = Math.max(1, Math.min(15, Number(args?.max_steps || config.maxSteps)));
      const minConf = Math.max(0.5, Math.min(0.99, Number(args?.min_confidence || config.minConfidence)));
      const useImage = args?.include_screenshot !== undefined ? Boolean(args.include_screenshot) : config.includeScreenshot;
      const inputText = typeof args?.input_text === 'string' ? args.input_text : '';
      const autoSend = Boolean(args?.auto_send);
      const signal = exec?.signal;

      const stepLogs = [];
      let lastTree = '';
      let typedOnce = false;

      for (let step = 1; step <= maxSteps; step++) {
        if (signal?.aborted) {
          return { text: `[ui_auto] Aborted at step ${step}.\nSteps:\n${stepLogs.join('\n')}` };
        }

        // Capture UI hierarchy + live screenshot in parallel for multimodal System One input
        const [treeRes, screenDataUrl] = await Promise.all([
          dispatchSwaiTool('ui', { action: 'dump_tree' }, 15000, { signal }),
          useImage ? captureScreenDataUrl(signal) : Promise.resolve(null)
        ]);

        if (!treeRes?.ok) {
          return {
            text: `[ui_auto] Handoff at step ${step}: dump_tree failed (${treeRes?.error || 'unknown'}).\nSteps:\n${stepLogs.join('\n')}`
          };
        }

        lastTree = String(treeRes.output || '');
        const candidates = parseUiCandidates(lastTree, 35);

        const criteria = {};
        for (const c of candidates) {
          criteria[c.ref] = `点击该界面元素: ${c.desc}`;
        }
        if (inputText && !typedOnce) {
          criteria.type_text = `当前输入框已聚焦或可直接输入文本「${inputText.slice(0, 40)}」`;
        }
        criteria.scroll_down = '目标元素尚未出现在当前视野，向下滑动查看更多内容';
        criteria.scroll_up = '向上滑动返回上方内容';
        criteria.back = '需要返回上一级页面或关闭当前浮层';
        criteria.wait = '页面正在加载中，短暂等待 1 秒后再观察';
        criteria.handoff = '当前情况复杂、模糊、需要输入额外未知信息或需要主模型慢思考接管';

        const stateText = [
          `[当前子目标]: ${goal}`,
          inputText ? `[待输入文本]: ${inputText} (${typedOnce ? '已输入' : '尚未输入'})` : '',
          `[进度]: 第 ${step}/${maxSteps} 步`,
          stepLogs.length > 0 ? `[历史动作]:\n${stepLogs.join('\n')}` : '[历史动作]: 无',
          `[当前界面控件树]:\n${lastTree.slice(0, 5500)}`
        ].filter(Boolean).join('\n\n');

        let decision;
        try {
          decision = await callSystemOne({
            baseUrl: config.baseUrl,
            apiKey: effectiveApiKey,
            model: config.model,
            stateText,
            imageDataUrl: screenDataUrl,
            imageDetail: config.imageDetail,
            timeoutMs: config.timeoutMs,
            signal,
            questions: {
              goal_done: {
                type: 'noul',
                instructions: `结合屏幕截图与控件树，判断子目标「${goal}」是否已经完成。`,
                criteria: {
                  true: '子目标已在当前屏幕上明确达成，不需要继续操作',
                  false: '子目标尚未达成，仍需继续操作'
                }
              },
              next_action: {
                type: 'choice',
                instructions: `结合屏幕截图与控件树，选择推进子目标「${goal}」的最佳下一步动作。`,
                criteria
              }
            }
          });
        } catch (apiErr) {
          return {
            text: `[ui_auto] System One API error at step ${step} (${apiErr?.message || String(apiErr)}). Handing back to main agent.\nSteps:\n${stepLogs.join('\n')}\n\n[Latest UI Tree]:\n${lastTree.slice(0, 3500)}`
          };
        }

        const answers = decision?.answers || {};
        const doneProb = extractNoulProb(answers.goal_done);
        const next = extractChoice(answers.next_action);

        if (doneProb >= minConf) {
          stepLogs.push(`Step ${step}: goal_done (p=${doneProb.toFixed(2)}, multimodal=${screenDataUrl ? 'yes' : 'no'})`);
          return {
            text: `[ui_auto] Sub-goal achieved in ${step - 1} action(s) (doneProb=${doneProb.toFixed(2)}).\nSteps:\n${stepLogs.join('\n')}\n\n[Final UI Tree]:\n${lastTree.slice(0, 2500)}`
          };
        }

        if (next.choice === 'handoff') {
          stepLogs.push(`Step ${step}: handoff (conf=${next.confidence.toFixed(2)})`);
          return {
            text: `[ui_auto] Handoff to main agent at step ${step} (conf=${next.confidence.toFixed(2)}).\nSteps:\n${stepLogs.join('\n')}\n\n[Current UI Tree]:\n${lastTree.slice(0, 3500)}`
          };
        }

        if (!next.choice || next.confidence < minConf) {
          const topChoices = Object.entries(next.probabilities || {})
            .sort((a, b) => Number(b[1]) - Number(a[1]))
            .slice(0, 3)
            .map(([k, v]) => `${k}=${Number(v).toFixed(2)}`)
            .join(', ');
          stepLogs.push(`Step ${step}: low_confidence (${next.choice || 'none'} conf=${next.confidence.toFixed(2)} < ${minConf})`);
          return {
            text: `[ui_auto] Low confidence at step ${step} (${topChoices || next.choice}); handing back to main agent.\nSteps:\n${stepLogs.join('\n')}\n\n[Current UI Tree]:\n${lastTree.slice(0, 3500)}`
          };
        }

        // Notify ThinkingCapsule of fast Jev step
        dispatchSwaiTool('swai_capsule_event', {
          event: { type: 'tool_start', toolName: 'ui_auto', summary: `Jev 第${step}步: ${next.choice}` }
        }, 1500).catch(() => {});

        // Execute selected action via existing UiTool primitives
        let actRes;
        if (next.choice.startsWith('@e')) {
          actRes = await dispatchSwaiTool('ui', { action: 'find_and_click', ref: next.choice }, 15000, { signal });
        } else if (next.choice === 'type_text' && inputText) {
          actRes = await dispatchSwaiTool('ui', { action: 'input_text', text: inputText, auto_send: autoSend }, 15000, { signal });
          if (actRes?.ok) {
            typedOnce = true;
          }
        } else if (next.choice === 'scroll_down') {
          actRes = await dispatchSwaiTool('ui', { action: 'swipe', direction: 'up' }, 10000, { signal });
        } else if (next.choice === 'scroll_up') {
          actRes = await dispatchSwaiTool('ui', { action: 'swipe', direction: 'down' }, 10000, { signal });
        } else if (next.choice === 'back') {
          actRes = await dispatchSwaiTool('ui', { action: 'back' }, 10000, { signal });
        } else if (next.choice === 'wait') {
          await new Promise((resolve) => setTimeout(resolve, 1000));
          actRes = { ok: true, output: 'waited 1000ms' };
        } else {
          return {
            text: `[ui_auto] Unrecognized choice "${next.choice}" at step ${step}; handing back.\nSteps:\n${stepLogs.join('\n')}`
          };
        }

        stepLogs.push(`Step ${step}: ${next.choice} (conf=${next.confidence.toFixed(2)}, multimodal=${screenDataUrl ? 'yes' : 'no'}, ok=${Boolean(actRes?.ok)})`);
        if (!actRes?.ok) {
          return {
            text: `[ui_auto] Action ${next.choice} failed at step ${step}: ${actRes?.error || actRes?.output || 'unknown'}.\nSteps:\n${stepLogs.join('\n')}\n\n[Current UI Tree]:\n${lastTree.slice(0, 3000)}`
          };
        }

        // Brief settle pause before next frame capture
        await new Promise((resolve) => setTimeout(resolve, 350));
      }

      return {
        text: `[ui_auto] Reached max_steps (${maxSteps}). Handing back to main agent to verify or continue.\nSteps:\n${stepLogs.join('\n')}\n\n[Latest UI Tree]:\n${lastTree.slice(0, 3000)}`
      };
    }
  }));

  // 2. General-purpose Multimodal System One Decision Tool
  ctx.tools.register(defineTool({
    name: 'jev_decide',
    description: 'Invoke Volcengine Ark System One (Jev) for fast structured multimodal decisions (noul / choice / score) with probability and confidence scores.',
    parameters: {
      state_text: { type: 'string', required: true, description: 'Text context / state to evaluate' },
      image_path: { type: 'string', description: 'Optional local image file path to attach as multimodal input' },
      capture_screen: { type: 'boolean', description: 'If true, automatically capture current HarmonyOS screen as multimodal image input' },
      questions: { type: 'object', additionalProperties: true, required: true, description: 'System One questions map (noul / choice / score)' }
    },
    output: {
      schema: TEXT_OUTPUT_SCHEMA,
      render: renderTextOutput
    },
    async execute(args, exec) {
      const config = resolveRuntimeConfig(rawConfig);
      if (!config.enabled || !config.apiKey) {
        return { text: '[jev_decide] Jev 快速决策未启用或未配置火山方舟 API Key。' };
      }
      let imageDataUrl = null;
      if (args?.image_path && typeof args.image_path === 'string') {
        const buf = await fsp.readFile(args.image_path);
        const isPng = buf.length >= 4 && buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4E && buf[3] === 0x47;
        imageDataUrl = `data:${isPng ? 'image/png' : 'image/jpeg'};base64,${buf.toString('base64')}`;
      } else if (args?.capture_screen) {
        imageDataUrl = await captureScreenDataUrl(exec?.signal);
      }
      const res = await callSystemOne({
        baseUrl: config.baseUrl,
        apiKey: config.apiKey,
        model: config.model,
        stateText: String(args?.state_text || ''),
        imageDataUrl,
        imageDetail: config.imageDetail,
        questions: args?.questions || {},
        timeoutMs: config.timeoutMs,
        signal: exec?.signal
      });
      return { text: JSON.stringify(res, null, 2) };
    }
  }));
}
