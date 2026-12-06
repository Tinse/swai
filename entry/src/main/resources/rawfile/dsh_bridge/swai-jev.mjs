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
  minConfidence: z.number().min(0.6).max(0.99).default(0.75).description('自动执行最低置信度（默认 0.75，低于此值不盲点并退回主模型）').volatile(),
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
 * When keepFile is true, preserves the JPEG file and returns { dataUrl, filePath } so Tier-3 handoff can share it.
 */
async function captureScreenDataUrl(signal, keepFile = false) {
  const tempDir = path.join(os.tmpdir(), 'swai_jev_caps');
  await fsp.mkdir(tempDir, { recursive: true });
  const id = `${Date.now()}_${randomUUID().slice(0, 8)}`;
  const targetPath = path.join(tempDir, `jev_${id}.jpeg`);
  const tmpLocal = `/data/local/tmp/_swai_jev_${id}.jpeg`;
  const escapedTarget = shellSingleQuote(targetPath);
  const escapedTmp = shellSingleQuote(tmpLocal);

  const snapCmd = `rm -f ${escapedTarget} ${escapedTmp} && ((snapshot_display -f ${escapedTarget} >/dev/null 2>&1 && [ -s ${escapedTarget} ]) || (snapshot_display -f ${escapedTmp} >/dev/null 2>&1 && [ -s ${escapedTmp} ] && cp ${escapedTmp} ${escapedTarget})) && chmod 666 ${escapedTarget} 2>/dev/null; rm -f ${escapedTmp}; [ -s ${escapedTarget} ]`;

  let ok = false;
  try {
    const res = await dispatchSwaiTool('bash', { command: snapCmd, timeout_seconds: 8 }, 10000, { signal });
    if (!res?.ok) {
      return keepFile ? { dataUrl: null, filePath: null } : null;
    }
    const buf = await fsp.readFile(targetPath);
    if (!buf || buf.length === 0) {
      return keepFile ? { dataUrl: null, filePath: null } : null;
    }
    const isPng = buf.length >= 4 && buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4E && buf[3] === 0x47;
    const mime = isPng ? 'image/png' : 'image/jpeg';
    const dataUrl = `data:${mime};base64,${buf.toString('base64')}`;
    ok = true;
    return keepFile ? { dataUrl, filePath: targetPath } : dataUrl;
  } catch (_) {
    return keepFile ? { dataUrl: null, filePath: null } : null;
  } finally {
    if (!keepFile || !ok) {
      fsp.unlink(targetPath).catch(() => {});
    }
  }
}

/**
 * Extract foreground App bundle & Page from UiTool dump_tree header:
 * "Screen: 1256x2760 | App: com.luna.hm.music | Page: MainPage | ..."
 */
function parseForegroundApp(treeText) {
  const s = String(treeText || '');
  const appM = /\bApp:\s*([^\s|]+)/.exec(s);
  const pageM = /\bPage:\s*([^\s|]+)/.exec(s);
  return {
    app: appM ? appM[1].trim() : 'unknown',
    page: pageM ? pageM[1].trim() : 'unknown'
  };
}

/**
 * Extract screen dimensions from UiTool dump_tree or OCR header (e.g. "Screen: 1256x2760" or "1256x2760").
 */
function parseScreenSize(treeText, ocrText) {
  const m1 = /Screen:\s*(\d+)x(\d+)/.exec(String(treeText || ''));
  if (m1) {
    return { width: Number(m1[1]), height: Number(m1[2]) };
  }
  const m2 = /(\d{3,4})x(\d{3,4})/.exec(String(ocrText || ''));
  if (m2) {
    return { width: Number(m2[1]), height: Number(m2[2]) };
  }
  return { width: 1256, height: 2760 };
}

/**
 * Extract interactive @ref elements (with exact center=(x,y) coordinates) from UiTool dump_tree text output.
 */
function parseUiCandidates(treeText, maxItems = 28) {
  const candidates = [];
  const seen = new Set();
  const lines = String(treeText || '').split(/\r?\n/);
  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line) continue;
    const refMatch = /(@e?\d+)\b/.exec(line);
    if (!refMatch) continue;
    const ref = refMatch[1];
    if (seen.has(ref)) continue;
    seen.add(ref);
    const centerMatch = /center=\((\d+),(\d+)\)/.exec(line);
    const x = centerMatch ? Number(centerMatch[1]) : null;
    const y = centerMatch ? Number(centerMatch[2]) : null;
    const desc = line.length > 120 ? `${line.slice(0, 117)}...` : line;
    candidates.push({ ref, x, y, desc });
    if (candidates.length >= maxItems) {
      break;
    }
  }
  return candidates;
}

/**
 * Extract OCR text blocks with exact (x, y) coordinates from UiTool OCR summary output.
 * Format: @ocr0 [Text] "领取成功" center=(1080,172) bounds=[990,145][1170,199]
 */
function parseOcrCandidates(ocrText, treeText, maxItems = 15) {
  const items = [];
  const treeLower = String(treeText || '').toLowerCase();
  const lines = String(ocrText || '').split(/\r?\n/);
  const re = /^@ocr(\d+)\s+\[Text\]\s+"([^"]*)"\s+center=\((\d+),(\d+)\)\s+bounds=\[(\d+),(\d+)\]\[(\d+),(\d+)\]/;
  for (const rawLine of lines) {
    const m = re.exec(rawLine.trim());
    if (!m) continue;
    const idx = m[1];
    const text = m[2].trim();
    if (!text) continue;
    const x = Number(m[3]);
    const y = Number(m[4]);
    const left = Number(m[5]);
    const top = Number(m[6]);
    const right = Number(m[7]);
    const bottom = Number(m[8]);
    // Skip short/duplicate text already clearly present in dump_tree unless it's a key action/close word
    const isActionKeyword = /跳过|关闭|领取|取消|确认|确定|知道了|跳过广告|继续|允许|同意|✕|×|X/i.test(text);
    if (!isActionKeyword && text.length >= 2 && treeLower.includes(`"${text.toLowerCase()}"`)) {
      continue;
    }
    items.push({
      key: `ocr_${idx}`,
      text,
      x,
      y,
      left,
      top,
      right,
      bottom,
      desc: `点击屏幕文字「${text.slice(0, 36)}」(${x},${y})`
    });
    if (items.length >= maxItems) {
      break;
    }
  }
  return items;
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

function unwrapVolatile(value) {
  return (value !== null && typeof value === 'object' && typeof value.get === 'function')
    ? value.get()
    : value;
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
  // Handle System One `{ choice: { optionA: 0.92, optionB: 0.08 } }` probability-map format
  if (answer.choice && typeof answer.choice === 'object' && !Array.isArray(answer.choice)) {
    const probs = answer.choice;
    let bestKey = '';
    let bestProb = 0;
    for (const [k, v] of Object.entries(probs)) {
      const num = Number(v);
      if (Number.isFinite(num) && num > bestProb) {
        bestProb = num;
        bestKey = k;
      }
    }
    return { choice: bestKey, confidence: bestProb, probabilities: probs };
  }
  const probs = (answer.probabilities && typeof answer.probabilities === 'object') ? answer.probabilities : {};
  let choice = String(answer.choice ?? answer.value ?? '');
  let confidence = typeof answer.confidence === 'number' ? answer.confidence : 0;
  if (!choice && Object.keys(probs).length > 0) {
    let bestKey = '';
    let bestProb = 0;
    for (const [k, v] of Object.entries(probs)) {
      const num = Number(v);
      if (Number.isFinite(num) && num > bestProb) {
        bestProb = num;
        bestKey = k;
      }
    }
    choice = bestKey;
    confidence = bestProb;
  } else if (confidence === 0 && choice && typeof probs[choice] === 'number') {
    confidence = probs[choice];
  }
  return { choice, confidence, probabilities: probs };
}

function resolveRuntimeConfig(rawConfig) {
  const enabledVal = unwrapVolatile(rawConfig?.enabled);
  const apiKeyVal = unwrapVolatile(rawConfig?.apiKey);
  const baseUrlVal = unwrapVolatile(rawConfig?.baseUrl);
  const modelVal = unwrapVolatile(rawConfig?.model);
  const includeScreenshotVal = unwrapVolatile(rawConfig?.includeScreenshot);
  const imageDetailVal = unwrapVolatile(rawConfig?.imageDetail);
  const minConfidenceVal = unwrapVolatile(rawConfig?.minConfidence);
  const maxStepsVal = unwrapVolatile(rawConfig?.maxSteps);
  const timeoutMsVal = unwrapVolatile(rawConfig?.timeoutMs);

  const enabled = Boolean(enabledVal);
  const explicitKey = String(apiKeyVal || '').trim();
  const effectiveApiKey = explicitKey || findFallbackArkApiKey();
  return {
    enabled,
    apiKey: effectiveApiKey,
    baseUrl: String(baseUrlVal || 'https://ark.cn-beijing.volces.com/api/v1/systemone').trim(),
    model: String(modelVal || 'doubao-seed-2-1-lite-260915').trim(),
    includeScreenshot: includeScreenshotVal !== false,
    imageDetail: imageDetailVal === 'high' ? 'high' : 'low',
    minConfidence: typeof minConfidenceVal === 'number' ? minConfidenceVal : 0.75,
    maxSteps: typeof maxStepsVal === 'number' ? maxStepsVal : 6,
    timeoutMs: typeof timeoutMsVal === 'number' ? timeoutMsVal : 12000
  };
}

export function apply(ctx, rawConfig) {
  const initCfg = resolveRuntimeConfig(rawConfig);
  console.error(`[swai-jev] Activated: enabled=${initCfg.enabled} hasApiKey=${Boolean(initCfg.apiKey)} model=${initCfg.model} multimodal=${initCfg.includeScreenshot}`);

  if (ctx.systemPrompt && typeof ctx.systemPrompt.section === 'function') {
    ctx.systemPrompt.section({
      name: 'tool:swai-jev-fast-ui-routing',
      order: 450,
      text: () => {
        const cfg = resolveRuntimeConfig(rawConfig);
        if (!cfg.enabled || !cfg.apiKey) {
          return '';
        }
        return [
          '# STRICT UI AUTOMATION TOOL PRIORITY (Jev ENABLED)',
          'Follow this exact 3-tier priority order for ALL HarmonyOS UI automation & screen inspection tasks (`minConfidence=' + cfg.minConfidence + '`):',
          '- **Priority 1 (ALWAYS FIRST — Fast Multimodal Vision)**: `ui_auto` (multi-step tapping, navigation, dismissing ads/popups, scrolling, typing) and `jev_decide` (fast 1s visual/state checks). Only call `ui(action="launch_app")` beforehand if opening a new app. **DO NOT** bypass `ui_auto` / `jev_decide` even if a loaded UI skill mentions `ui` or `capture_screen`.',
          '- **Priority 2 (ONLY AFTER `ui_auto` returns `handoff` or `low_confidence`)**: Use native `ui` (`dump_tree` / `ocr` / `find_and_click` / `click_point` / `back`) or `capture_screen` to resolve the single blocked step, then **immediately return to Priority 1 (`ui_auto`)** for subsequent steps.',
          '- **Priority 3 (LAST RESORT ONLY — Code / Pixel Scripts)**: `offline_code` (Python PIL pixel scanning / ASCII grid analysis) or shell `snapshot_display` scripts are **STRICTLY FORBIDDEN** for locating UI buttons or inspecting screen state unless BOTH Priority 1 (`ui_auto` / `jev_decide`) AND Priority 2 (`ui` / `ocr`) have already been tried and failed.'
        ].join('\n');
      }
    });
  }

  // 1. Autonomous System-1 Multimodal UI Sub-Loop Tool
  ctx.tools.register(defineTool({
    name: 'ui_auto',
    description: 'PREFERRED fast System-1 multimodal (UI tree + live screenshot) UI automation loop powered by Jev / Volcengine System One. Use this instead of repeated `ui` + `capture_screen` turns to accomplish multi-step HarmonyOS screen sub-goals (navigating, tapping, dismissing popups, scrolling, typing). Automatically stops and hands back control with the latest UI tree if confidence is low or `handoff` is selected.',
    parameters: {
      goal: { type: 'string', required: true, description: 'Clear sub-goal to accomplish on screen (e.g. "关闭广告弹窗并点击搜索框")' },
      bundle_name: { type: 'string', description: 'Optional target app bundle name (e.g. "com.luna.hm.music"). If current screen is Swai itself or another app, ui_auto will verify/launch this app first.' },
      input_text: { type: 'string', description: 'Optional text to enter once an input field is focused or selected' },
      auto_send: { type: 'boolean', description: 'Whether to submit/send after typing input_text' },
      max_steps: { type: 'number', description: 'Override max steps for this sub-goal (1-15)' },
      min_confidence: { type: 'number', description: 'Override confidence threshold (0.70-0.99, default 0.75; below 0.70 is clamped to prevent blind clicks)' },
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
        console.error(`[swai-jev] ui_auto skipped: enabled=${config.enabled} hasApiKey=${Boolean(effectiveApiKey)}`);
        return { text: '[ui_auto] Jev 快速决策未启用或未配置火山方舟 API Key，请改用默认 ui 工具逐步执行。' };
      }
      const goal = String(args?.goal || '').trim();
      if (!goal) {
        return { text: 'Error: goal is required for ui_auto.' };
      }
      const maxSteps = Math.max(1, Math.min(15, Number(args?.max_steps || config.maxSteps)));
      const minConf = Math.max(0.70, Math.min(0.99, Number(args?.min_confidence || config.minConfidence)));
      const targetBundle = typeof args?.bundle_name === 'string' ? args.bundle_name.trim() : '';
      const useImage = args?.include_screenshot !== undefined ? Boolean(args.include_screenshot) : config.includeScreenshot;
      const inputText = typeof args?.input_text === 'string' ? args.input_text : '';
      const autoSend = Boolean(args?.auto_send);
      const signal = exec?.signal;

      console.error(`[swai-jev] ui_auto start: goal="${goal.slice(0, 80)}" bundle=${targetBundle || 'none'} maxSteps=${maxSteps} minConf=${minConf} multimodal=${useImage} model=${config.model}`);

      const stepLogs = [];
      let lastTree = '';
      let lastFg = { app: 'unknown', page: 'unknown' };
      let typedOnce = false;
      let prevScreenSig = '';
      let lastChosenAction = '';
      let consecutiveSameAction = 0;
      const blockedActions = new Set();

      if (targetBundle) {
        const launchRes = await dispatchSwaiTool('ui', { action: 'launch_app', bundle_name: targetBundle }, 15000, { signal }).catch(() => null);
        stepLogs.push(`Pre-step: launch_app(${targetBundle}) ok=${Boolean(launchRes?.ok)}`);
        await new Promise((resolve) => setTimeout(resolve, 1000));
      }

      for (let step = 1; step <= maxSteps; step++) {
        if (signal?.aborted) {
          return { text: `[ui_auto] Aborted at step ${step}.\nSteps:\n${stepLogs.join('\n')}` };
        }

        // Tier 1 (Fast Path): parallel dump_tree + live screenshot ONLY (~1.2s total, zero OCR overhead).
        // OCR is escalated dynamically in Tier 2 ONLY when tree is empty/failed OR Jev's confidence is below threshold!
        const capStart = Date.now();
        const [treeRes, screenCap] = await Promise.all([
          dispatchSwaiTool('ui', { action: 'dump_tree' }, 12000, { signal }),
          useImage ? captureScreenDataUrl(signal, true) : Promise.resolve({ dataUrl: null, filePath: null })
        ]);
        const screenDataUrl = screenCap?.dataUrl || null;
        const screenFilePath = screenCap?.filePath || null;

        lastTree = String(treeRes?.ok ? (treeRes.output || '') : '');
        lastFg = parseForegroundApp(lastTree);

        // Guardrail 1: NEVER blindly click inside Swai's own UI when automating another app!
        if (lastFg.app === 'com.shuwei.shellbridge' && !/Swai|设置|调试/i.test(goal)) {
          if (screenFilePath) fsp.unlink(screenFilePath).catch(() => {});
          console.error(`[swai-jev] step ${step} ABORTED: Swai itself is in foreground (${lastFg.app}), refusing blind clicks`);
          return {
            text: `[ui_auto] STATUS: NOT_COMPLETED (WRONG_APP)\nForeground: App=${lastFg.app} | Page=${lastFg.page}\nReason: 当前前台仍是 Swai 自身界面，目标应用尚未打开。请先调用 ui(action="launch_app", bundle_name=...) 启动目标应用，或在调用 ui_auto 时传入 bundle_name。\nSteps:\n${stepLogs.join('\n')}`
          };
        }

        const candidates = parseUiCandidates(lastTree, 28);
        let ocrRan = false;
        let lastOcr = '';
        let ocrCandidates = [];

        if (!treeRes?.ok || candidates.length === 0) {
          const ocrRes = await dispatchSwaiTool('ui', { action: 'ocr', limit: 30, skip_dump: true }, 10000, { signal }).catch(() => null);
          ocrRan = true;
          lastOcr = String(ocrRes?.ok ? (ocrRes.output || '') : '');
          if (!treeRes?.ok && !ocrRes?.ok) {
            return {
              text: `[ui_auto] Handoff at step ${step}: dump_tree & ocr failed (${treeRes?.error || 'unknown'}).\nSteps:\n${stepLogs.join('\n')}${screenFilePath ? `\n\n[Latest Screenshot]: ${screenFilePath}` : ''}`
            };
          }
        }
        const captureMs = Date.now() - capStart;
        const screen = parseScreenSize(lastTree, lastOcr);
        if (ocrRan) {
          ocrCandidates = parseOcrCandidates(lastOcr, lastTree, 15);
        }

        // Anti-repeat guard: block repeating the exact same action if screen didn't change OR repeated >=2 times consecutively
        const currScreenSig = `${lastTree.length}:${lastTree.slice(0, 320)}`;
        if (step > 1 && lastChosenAction && lastChosenAction !== 'wait' && (currScreenSig === prevScreenSig || consecutiveSameAction >= 2)) {
          blockedActions.add(lastChosenAction);
          stepLogs.push(`Note: 上一步动作 ${lastChosenAction} 未能推进界面，已屏蔽该项以避免重复误点`);
        } else if (step > 1 && currScreenSig !== prevScreenSig) {
          blockedActions.clear();
        }
        prevScreenSig = currScreenSig;

        const coordActions = new Map();
        const criteria = {};
        const mergeOcrIntoCriteria = (ocrItems) => {
          for (const o of ocrItems) {
            if (!blockedActions.has(o.key)) {
              criteria[o.key] = o.desc;
              coordActions.set(o.key, { x: o.x, y: o.y, label: o.text });
            }
          }
          const topAdOcr = ocrItems.find((o) =>
            o.y < screen.height * 0.16 &&
            o.x > screen.width * 0.45 &&
            /领取成功|跳过|关闭|奖励|广告|秒/.test(o.text)
          );
          if (topAdOcr && topAdOcr.right < screen.width - 18 && !blockedActions.has('ocr_close_right')) {
            const closeX = Math.min(screen.width - 32, topAdOcr.right + 34);
            const closeY = topAdOcr.y;
            criteria.ocr_close_right = `点击「${topAdOcr.text}」右侧的关闭图标 ✕ (${closeX},${closeY})`;
            coordActions.set('ocr_close_right', { x: closeX, y: closeY, label: `${topAdOcr.text} 右侧 ✕` });
          }
        };

        for (const c of candidates) {
          if (!blockedActions.has(c.ref)) {
            criteria[c.ref] = `点击该界面元素: ${c.desc}`;
            if (typeof c.x === 'number' && typeof c.y === 'number') {
              coordActions.set(c.ref, { x: c.x, y: c.y, label: c.ref });
            }
          }
        }
        if (ocrCandidates.length > 0) {
          mergeOcrIntoCriteria(ocrCandidates);
        }

        // Standard pure-icon corner hotspots (for unlabeled ✕ / back icons outside native tree)
        if (!blockedActions.has('top_right_close')) {
          const trX = Math.round(screen.width * 0.945);
          const trY = Math.round(screen.height * 0.064);
          criteria.top_right_close = `点击屏幕右上角关闭/✕图标 (${trX},${trY})`;
          coordActions.set('top_right_close', { x: trX, y: trY, label: '右上角 ✕' });
        }
        if (!blockedActions.has('top_left_close')) {
          const tlX = Math.round(screen.width * 0.07);
          const tlY = Math.round(screen.height * 0.064);
          criteria.top_left_close = `点击屏幕左上角返回/关闭图标 (${tlX},${tlY})`;
          coordActions.set('top_left_close', { x: tlX, y: tlY, label: '左上角返回/✕' });
        }

        if (inputText && !typedOnce) {
          criteria.type_text = `当前输入框已聚焦或可直接输入文本「${inputText.slice(0, 40)}」`;
        }
        criteria.scroll_down = '目标元素尚未出现在当前视野，向下滑动查看更多内容';
        criteria.scroll_up = '向上滑动返回上方内容';
        criteria.back = '需要返回上一级页面或关闭当前浮层';
        criteria.wait = '仅当屏幕完全空白、加载转圈或明确显示广告倒计时秒数时才等待；只要目标按钮已可见就必须直接点击，不要选 wait';
        criteria.handoff = '仅当所有候选项（控件、OCR文字、关闭热区）都完全不包含目标且无法通过滑动/返回推进时才交回主模型';

        const buildStateText = () => [
          `[当前子目标]: ${goal}`,
          inputText ? `[待输入文本]: ${inputText} (${typedOnce ? '已输入' : '尚未输入'})` : '',
          `[进度]: 第 ${step}/${maxSteps} 步 (屏幕 ${screen.width}x${screen.height})`,
          stepLogs.length > 0 ? `[历史动作]:\n${stepLogs.join('\n')}` : '[历史动作]: 无',
          lastTree ? `[当前界面控件树]:\n${lastTree.slice(0, 4500)}` : '',
          lastOcr ? `[当前屏幕 OCR 文字与坐标]:\n${lastOcr.slice(0, 2200)}` : ''
        ].filter(Boolean).join('\n\n');

        const queryJev = async () => {
          const t0 = Date.now();
          const res = await callSystemOne({
            baseUrl: config.baseUrl,
            apiKey: effectiveApiKey,
            model: config.model,
            stateText: buildStateText(),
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
          const ans = (res && typeof res.answers === 'object' && res.answers !== null)
            ? res.answers
            : (res && typeof res === 'object' ? res : {});
          return {
            latencyMs: Date.now() - t0,
            doneProb: extractNoulProb(ans.goal_done),
            next: extractChoice(ans.next_action)
          };
        };

        let evalRes;
        try {
          evalRes = await queryJev();
        } catch (apiErr) {
          console.error(`[swai-jev] step ${step} API error: ${apiErr?.message || String(apiErr)}`);
          return {
            text: `[ui_auto] System One API error at step ${step} (${apiErr?.message || String(apiErr)}). Handing back to main agent.\nSteps:\n${stepLogs.join('\n')}\n\n[Latest UI Tree]:\n${lastTree.slice(0, 3500)}${screenFilePath ? `\n\n[Latest Screenshot]: ${screenFilePath}` : ''}`
          };
        }

        let { latencyMs, doneProb, next } = evalRes;
        console.error(`[swai-jev] step ${step}/${maxSteps} (Tier1): capture=${captureMs}ms api=${latencyMs}ms tree=${candidates.length} ocr=${ocrCandidates.length} multimodal=${screenDataUrl ? 'yes' : 'no'} doneProb=${doneProb.toFixed(2)} next=${next.choice || 'none'}(${next.confidence.toFixed(2)})`);

        // Tier 2 (Confidence-Driven OCR Escalation): if Tier 1 had low confidence or handoff and OCR hasn't run yet,
        // enrich candidates with CoreVision OCR + ad-close anchors and let Jev re-evaluate BEFORE falling back to System 2!
        const needsTier2Ocr = !ocrRan && doneProb < minConf && (!next.choice || next.choice === 'handoff' || next.confidence < minConf);
        if (needsTier2Ocr) {
          const ocrStart = Date.now();
          const ocrRes = await dispatchSwaiTool('ui', { action: 'ocr', limit: 30, skip_dump: true }, 10000, { signal }).catch(() => null);
          const ocrMs = Date.now() - ocrStart;
          ocrRan = true;
          lastOcr = String(ocrRes?.ok ? (ocrRes.output || '') : '');
          ocrCandidates = parseOcrCandidates(lastOcr, lastTree, 15);
          if (ocrCandidates.length > 0) {
            mergeOcrIntoCriteria(ocrCandidates);
            try {
              const retryRes = await queryJev();
              latencyMs = retryRes.latencyMs;
              doneProb = retryRes.doneProb;
              next = retryRes.next;
              console.error(`[swai-jev] step ${step}/${maxSteps} (Tier2+OCR): ocr=${ocrMs}ms api=${latencyMs}ms ocrItems=${ocrCandidates.length} doneProb=${doneProb.toFixed(2)} next=${next.choice || 'none'}(${next.confidence.toFixed(2)})`);
            } catch (retryErr) {
              console.error(`[swai-jev] step ${step} Tier2 API error: ${retryErr?.message || String(retryErr)}`);
            }
          } else {
            console.error(`[swai-jev] step ${step}/${maxSteps} (Tier2+OCR): ocr=${ocrMs}ms found 0 new text items, proceeding to Tier3 handoff`);
          }
        }

        const buildRichHandoffContext = () => [
          lastTree ? `[Current UI Tree]:\n${lastTree.slice(0, 3200)}` : '',
          lastOcr ? `[Current OCR Text & Coordinates]:\n${lastOcr.slice(0, 2000)}` : '',
          screenFilePath ? `[Latest Screenshot File]: ${screenFilePath}` : ''
        ].filter(Boolean).join('\n\n');

        const doneThreshold = step === 1 ? Math.max(0.85, minConf) : minConf;
        if (doneProb >= doneThreshold) {
          if (screenFilePath) fsp.unlink(screenFilePath).catch(() => {});
          stepLogs.push(`Step ${step}: goal_done (p=${doneProb.toFixed(2)}, multimodal=${screenDataUrl ? 'yes' : 'no'})`);
          return {
            text: `[ui_auto] STATUS: COMPLETED (in ${step - 1} action(s), doneProb=${doneProb.toFixed(2)})\nForeground: App=${lastFg.app} | Page=${lastFg.page}\nSteps:\n${stepLogs.join('\n')}\n\n[Final UI Tree]:\n${lastTree.slice(0, 2500)}`
          };
        }

        if (next.choice === 'handoff') {
          stepLogs.push(`Step ${step}: handoff (conf=${next.confidence.toFixed(2)})`);
          return {
            text: `[ui_auto] STATUS: NOT_COMPLETED (HANDOFF at step ${step}, conf=${next.confidence.toFixed(2)})\nForeground: App=${lastFg.app} | Page=${lastFg.page}\nSteps:\n${stepLogs.join('\n')}\n\n${buildRichHandoffContext()}`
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
            text: `[ui_auto] STATUS: NOT_COMPLETED (LOW_CONFIDENCE at step ${step}: ${topChoices || next.choice} < ${minConf}; refused blind click)\nForeground: App=${lastFg.app} | Page=${lastFg.page}\nSteps:\n${stepLogs.join('\n')}\n\n${buildRichHandoffContext()}`
          };
        }

        // We're executing a confident Tier1/Tier2 action; clean up this step's temporary screenshot
        if (screenFilePath) fsp.unlink(screenFilePath).catch(() => {});

        // Notify ThinkingCapsule of fast Jev step
        dispatchSwaiTool('swai_capsule_event', {
          event: { type: 'tool_start', toolName: 'ui_auto', summary: `Jev 第${step}步: ${next.choice}` }
        }, 1500).catch(() => {});

        // Execute selected action via fast direct click_point (avoids 3.5s redundant dumpLayout & @ref index shift!)
        if (next.choice === lastChosenAction) {
          consecutiveSameAction += 1;
        } else {
          lastChosenAction = next.choice;
          consecutiveSameAction = 1;
        }
        const actStart = Date.now();
        let actRes;
        let actDetail = next.choice;
        if (coordActions.has(next.choice)) {
          const pt = coordActions.get(next.choice);
          actDetail = `${next.choice}@(${pt.x},${pt.y})`;
          actRes = await dispatchSwaiTool('ui', { action: 'click_point', x: pt.x, y: pt.y }, 10000, { signal });
        } else if (/^@e?\d+$/.test(next.choice)) {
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
        console.error(`[swai-jev] step ${step} EXEC ${actDetail}: ok=${Boolean(actRes?.ok)} (${Date.now() - actStart}ms)`);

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
        text: `[ui_auto] STATUS: NOT_COMPLETED (MAX_STEPS=${maxSteps} reached; goal NOT verified as completed)\nForeground: App=${lastFg.app} | Page=${lastFg.page}\nSteps:\n${stepLogs.join('\n')}\n\n[Latest UI Tree]:\n${lastTree.slice(0, 3000)}`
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
