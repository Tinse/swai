/**
 * Swai Jev (System One) Fast Decision & Micro-Loop Helper for DeepSeek Harness (DSH).
 *
 * Supports Volcengine Ark System One and TypeSafe AI Jev endpoints with:
 * - Parallel multi-question evaluation (`choice`, `noul`, `score`, and `box` grounding)
 * - Automatic screenshot downscaling via `swai-sharp` before upload to slash latency
 * - Loopback authenticated proxy (`SWAI_JEV_LOCAL_URL`) shared by `swai_ui` and `browser_act`
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import z from '@deepseek-ai/schemastery';
import { defineTool } from '@deepseek-ai/dsh-tools';
import { dispatchSwaiTool } from './bridge-client.mjs';

export const name = 'swai-jev';
export const inject = ['tools'];

export const Config = z.object({
  enabled: z.boolean().default(false).description('启用 Jev (System One) 快速决策/微循环辅助（jev_decide、swai_ui、browser_act）').volatile(),
  provider: z.union(['auto', 'ark', 'typesafe']).default('auto').description('System One 后端协议（auto 自动按 URL 识别，ark 火山方舟，typesafe TypeSafe AI）').volatile(),
  apiKey: z.string().role('secret').default('').description('System One API Key（留空则自动复用 DSH 已配置的火山方舟 Key）').volatile(),
  baseUrl: z.string().default('https://ark.cn-beijing.volces.com/api/v1/systemone').description('System One API 接口地址').volatile(),
  model: z.string().default('doubao-seed-2-1-lite-260915').description('System One 决策模型 ID').volatile(),
  imageDetail: z.union(['low', 'high']).default('low').description('附带截图时的视觉精细度（low 更快，high 适合小字）').volatile(),
  maxImageDim: z.natural().min(256).max(1600).default(720).description('附带截图上传前最大短边像素（缩放以降低传输与编码延迟）').volatile(),
  timeoutMs: z.natural().min(2000).max(30000).default(10000).description('单次 System One 请求超时 (ms)').volatile()
});

const TEXT_OUTPUT_SCHEMA = {
  type: 'object',
  additionalProperties: false,
  properties: { text: { type: 'string', required: true } }
};

function renderTextOutput(_args, value) {
  return [{ type: 'text', text: typeof value === 'string' ? value : (value?.text || JSON.stringify(value)) }];
}

function shellSingleQuote(str) {
  return `'${String(str).replace(/'/g, "'\\''")}'`;
}

function unwrapVolatile(value) {
  return (value !== null && typeof value === 'object' && typeof value.get === 'function') ? value.get() : value;
}

function findFallbackArkApiKey() {
  const envKey = (process.env.ARK_API_KEY || process.env.VOLCENGINE_ARK_API_KEY || '').trim();
  if (envKey.length > 0) return envKey;
  const dshHome = (process.env.DSH_HOME || (process.env.HOME ? path.join(process.env.HOME, '.dsh') : '')).trim();
  if (!dshHome) return '';
  for (const fname of ['dsh.yml', 'dsh.yaml', 'config.yml', 'config.yaml', 'settings.yml', 'settings.yaml']) {
    const filePath = path.join(dshHome, fname);
    try {
      if (!fs.existsSync(filePath)) continue;
      const content = fs.readFileSync(filePath, 'utf8');
      if (!/volces\.com|ark\.cn-|volcengine/i.test(content)) continue;
      const lines = content.split(/\r?\n/);
      for (let i = 0; i < lines.length; i++) {
        if (!/volces\.com|ark\.cn-|volcengine/i.test(lines[i])) continue;
        for (let j = Math.max(0, i - 8); j < Math.min(lines.length, i + 12); j++) {
          const m = /apiKey\s*:\s*['"]?([A-Za-z0-9._-]{16,})['"]?/i.exec(lines[j]);
          if (m && m[1]) return m[1].trim();
        }
      }
    } catch (_) {}
  }
  return '';
}

function detectProvider(providerCfg, baseUrl) {
  const explicit = String(providerCfg || 'auto').trim().toLowerCase();
  if (explicit === 'ark' || explicit === 'typesafe') return explicit;
  return /typesafe\.ai/i.test(String(baseUrl || '')) ? 'typesafe' : 'ark';
}

function resolveRuntimeConfig(rawConfig) {
  const explicitKey = String(unwrapVolatile(rawConfig?.apiKey) || '').trim();
  const baseUrl = String(unwrapVolatile(rawConfig?.baseUrl) || 'https://ark.cn-beijing.volces.com/api/v1/systemone').trim();
  const provider = detectProvider(unwrapVolatile(rawConfig?.provider), baseUrl);
  const envKey = provider === 'typesafe'
    ? (process.env.TYPESAFE_API_KEY || '').trim()
    : '';
  const maxDimRaw = unwrapVolatile(rawConfig?.maxImageDim);
  const maxImageDim = typeof maxDimRaw === 'number' && Number.isFinite(maxDimRaw)
    ? Math.min(1600, Math.max(256, Math.round(maxDimRaw)))
    : 720;
  return {
    enabled: Boolean(unwrapVolatile(rawConfig?.enabled)),
    provider,
    apiKey: explicitKey || envKey || findFallbackArkApiKey(),
    baseUrl,
    model: String(unwrapVolatile(rawConfig?.model) || (provider === 'typesafe' ? 'jev-latest' : 'doubao-seed-2-1-lite-260915')).trim(),
    imageDetail: unwrapVolatile(rawConfig?.imageDetail) === 'high' ? 'high' : 'low',
    maxImageDim,
    timeoutMs: typeof unwrapVolatile(rawConfig?.timeoutMs) === 'number' ? unwrapVolatile(rawConfig?.timeoutMs) : 10000
  };
}

let sharpModPromise = null;
async function loadSwaiSharp() {
  if (!sharpModPromise) {
    sharpModPromise = import('./swai-sharp.mjs').catch(() => null);
  }
  return sharpModPromise;
}

function bufferToImageDataUrl(buf) {
  const isPng = buf.length >= 4 && buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4E && buf[3] === 0x47;
  const isWebp = buf.length >= 12 && buf.toString('ascii', 0, 4) === 'RIFF' && buf.toString('ascii', 8, 12) === 'WEBP';
  const mime = isPng ? 'image/png' : (isWebp ? 'image/webp' : 'image/jpeg');
  return `data:${mime};base64,${buf.toString('base64')}`;
}

async function readScaledImageDataUrl(filePath, { imageDetail = 'low', maxImageDim = 720 } = {}) {
  const rawBuf = await fsp.readFile(filePath);
  if (!rawBuf || rawBuf.length === 0) return null;
  const targetShortSide = imageDetail === 'high' ? Math.min(1600, Math.round(maxImageDim * 1.5)) : maxImageDim;
  try {
    const sharpMod = await loadSwaiSharp();
    const sharpFn = sharpMod?.default;
    const probeImage = sharpMod?.probeImage;
    if (typeof sharpFn === 'function' && typeof probeImage === 'function') {
      const meta = probeImage(rawBuf);
      const shortSide = Math.min(meta?.width || 0, meta?.height || 0);
      if (shortSide > targetShortSide && meta.width > 0 && meta.height > 0) {
        const scale = targetShortSide / shortSide;
        const w = Math.max(64, Math.round(meta.width * scale));
        const h = Math.max(64, Math.round(meta.height * scale));
        const resized = await sharpFn(rawBuf)
          .resize(w, h, { fit: 'inside', withoutEnlargement: true })
          .jpeg({ quality: imageDetail === 'high' ? 82 : 70 })
          .toBuffer();
        if (resized && resized.length > 0 && resized.length < rawBuf.length) {
          return `data:image/jpeg;base64,${resized.toString('base64')}`;
        }
      }
    }
  } catch (_) {
    // Fallback cleanly to original bytes when hardware image bridge is unavailable
  }
  return bufferToImageDataUrl(rawBuf);
}

async function captureCleanScreenDataUrl(signal, scaleOpts) {
  const tempDir = path.join(os.tmpdir(), 'swai_jev_caps');
  await fsp.mkdir(tempDir, { recursive: true });
  const id = `${Date.now()}_${randomUUID().slice(0, 8)}`;
  const targetPath = path.join(tempDir, `cap_${id}.jpeg`);
  const tmpLocal = `/data/local/tmp/_swai_jev_${id}.jpeg`;
  const cmd = `rm -f ${shellSingleQuote(targetPath)} ${shellSingleQuote(tmpLocal)} && ` +
    `snapshot_display -f ${shellSingleQuote(tmpLocal)} >/dev/null 2>&1 && [ -s ${shellSingleQuote(tmpLocal)} ] && ` +
    `cp ${shellSingleQuote(tmpLocal)} ${shellSingleQuote(targetPath)} && chmod 666 ${shellSingleQuote(targetPath)} 2>/dev/null; ` +
    `rm -f ${shellSingleQuote(tmpLocal)}; [ -s ${shellSingleQuote(targetPath)} ]`;
  try {
    const res = await dispatchSwaiTool('bash', { command: cmd, timeout_seconds: 8 }, 10000, { signal });
    if (!res?.ok) return null;
    return await readScaledImageDataUrl(targetPath, scaleOpts);
  } catch (_) {
    return null;
  } finally {
    fsp.unlink(targetPath).catch(() => {});
  }
}

function hasBoxQuestion(questions) {
  if (!questions || typeof questions !== 'object') return false;
  return Object.values(questions).some((q) => q && typeof q === 'object' && String(q.type || '').toLowerCase() === 'box');
}

async function callSystemOne({ baseUrl, provider, apiKey, model, stateText, imageDataUrl, imageDetail, questions, timeoutMs, signal }) {
  const resolvedProvider = detectProvider(provider, baseUrl);
  const buildState = (useObj) => {
    const parts = [{ type: 'text', text: stateText }];
    if (imageDataUrl) {
      parts.push({ type: 'image', image_url: useObj ? { url: imageDataUrl } : imageDataUrl, detail: imageDetail || 'low' });
    }
    return parts;
  };
  const doRequest = async (useObj) => {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), Math.max(2000, Number(timeoutMs) || 10000));
    const onAbort = () => controller.abort();
    if (signal) {
      if (signal.aborted) { clearTimeout(timer); throw new Error('Aborted by caller'); }
      signal.addEventListener('abort', onAbort, { once: true });
    }
    try {
      const headers = {
        'Content-Type': 'application/json',
        'Authorization': `Bearer ${apiKey}`
      };
      if (resolvedProvider === 'typesafe') {
        if (imageDataUrl || hasBoxQuestion(questions)) {
          headers['TypeSafe-Danger-Zone-Images'] = 'true';
        }
      } else {
        headers['ark-beta-systemone-api'] = 'true';
      }
      // Uses persistent HTTP Keep-Alive (no Connection: close) to avoid repeated TLS handshakes.
      const resp = await fetch(baseUrl, {
        method: 'POST',
        headers,
        body: JSON.stringify({ model, state: buildState(useObj), questions }),
        signal: controller.signal
      });
      const text = await resp.text();
      let json = null;
      try { json = JSON.parse(text); } catch (_) {}
      return { ok: resp.ok, status: resp.status, text, json };
    } finally {
      clearTimeout(timer);
      if (signal) signal.removeEventListener('abort', onAbort);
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

function startLocalFastJudgeProxy(rawConfig) {
  const token = randomUUID();
  const server = http.createServer(async (req, res) => {
    const sendJson = (code, obj) => {
      const body = JSON.stringify(obj);
      res.writeHead(code, { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(body) });
      res.end(body);
    };
    if (req.method !== 'POST' || req.url !== '/decide') {
      return sendJson(404, { ok: false, reason: 'not_found' });
    }
    if (req.headers['x-swai-token'] !== token) {
      return sendJson(403, { ok: false, reason: 'forbidden' });
    }
    const config = resolveRuntimeConfig(rawConfig);
    if (!config.enabled || !config.apiKey) {
      return sendJson(200, { ok: false, reason: 'jev_disabled' });
    }
    try {
      const chunks = [];
      let total = 0;
      for await (const c of req) {
        total += c.length;
        if (total > 512 * 1024) return sendJson(413, { ok: false, reason: 'payload_too_large' });
        chunks.push(c);
      }
      const parsed = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
      const effectiveDetail = parsed.image_detail === 'high' ? 'high' : (parsed.image_detail === 'low' ? 'low' : config.imageDetail);
      let imageDataUrl = null;
      if (typeof parsed.image_path === 'string' && parsed.image_path.trim().length > 0) {
        try {
          imageDataUrl = await readScaledImageDataUrl(parsed.image_path.trim(), {
            imageDetail: effectiveDetail,
            maxImageDim: config.maxImageDim
          });
        } catch (_) {}
      }
      const apiRes = await callSystemOne({
        baseUrl: config.baseUrl,
        provider: config.provider,
        apiKey: config.apiKey,
        model: config.model,
        stateText: String(parsed.state_text || ''),
        imageDataUrl,
        imageDetail: effectiveDetail,
        questions: parsed.questions || {},
        timeoutMs: config.timeoutMs
      });
      const answers = (apiRes && typeof apiRes.answers === 'object' && apiRes.answers !== null)
        ? apiRes.answers
        : apiRes;
      return sendJson(200, { ok: true, answers });
    } catch (err) {
      return sendJson(200, { ok: false, reason: 'api_error', error: err?.message || String(err) });
    }
  });

  server.listen(0, '127.0.0.1', () => {
    const addr = server.address();
    if (addr && typeof addr === 'object' && addr.port) {
      process.env.SWAI_JEV_LOCAL_URL = `http://127.0.0.1:${addr.port}/decide`;
      process.env.SWAI_JEV_LOCAL_TOKEN = token;
    }
  });
  server.unref();
  return server;
}

export function apply(ctx, rawConfig) {
  globalThis.__SWAI_JEV_ACTIVE__ = false;
  const initCfg = resolveRuntimeConfig(rawConfig);
  const proxyServer = startLocalFastJudgeProxy(rawConfig);
  if (typeof ctx?.on === 'function') {
    try {
      ctx.on('dispose', () => {
        try { proxyServer.close(); } catch (_) {}
        delete process.env.SWAI_JEV_LOCAL_URL;
        delete process.env.SWAI_JEV_LOCAL_TOKEN;
      });
    } catch (_) {}
  }
  console.error(`[swai-jev] Activated (fast-judge + swai_ui proxy): enabled=${initCfg.enabled} hasApiKey=${Boolean(initCfg.apiKey)} model=${initCfg.model}`);

  ctx.tools.register(defineTool({
    name: 'jev_decide',
    description: 'Fast System One structured decision engine (supports Volcengine Ark / TypeSafe Jev). Evaluates multiple parallel questions (`choice`, `noul`, `score`, `box`) in one forward pass with calibrated probabilities. Prefer pure text state when DOM/AXTree is full; attach screenshot only when visual context is required.',
    parameters: {
      state_text: { type: 'string', required: true, description: 'Concise text context / state to evaluate' },
      image_path: { type: 'string', description: 'Optional local image file path to attach (auto-scaled before upload)' },
      capture_screen: { type: 'boolean', description: 'Attach a clean scaled current screen capture as multimodal input' },
      image_detail: { type: 'string', enum: ['low', 'high'], description: 'Optional per-call image detail override' },
      questions: { type: 'object', additionalProperties: true, required: true, description: 'System One questions map supporting parallel `choice` / `noul` / `score` / `box` primitives' }
    },
    output: { schema: TEXT_OUTPUT_SCHEMA, render: renderTextOutput },
    async execute(args, exec) {
      const config = resolveRuntimeConfig(rawConfig);
      if (!config.enabled || !config.apiKey) {
        return { text: '[jev_decide] Jev 未启用或未配置 System One API Key。' };
      }
      const effectiveDetail = args?.image_detail === 'high' ? 'high' : (args?.image_detail === 'low' ? 'low' : config.imageDetail);
      let imageDataUrl = null;
      if (args?.image_path && typeof args.image_path === 'string') {
        imageDataUrl = await readScaledImageDataUrl(args.image_path, {
          imageDetail: effectiveDetail,
          maxImageDim: config.maxImageDim
        });
      } else if (args?.capture_screen) {
        imageDataUrl = await captureCleanScreenDataUrl(exec?.signal, {
          imageDetail: effectiveDetail,
          maxImageDim: config.maxImageDim
        });
      }
      const res = await callSystemOne({
        baseUrl: config.baseUrl,
        provider: config.provider,
        apiKey: config.apiKey,
        model: config.model,
        stateText: String(args?.state_text || ''),
        imageDataUrl,
        imageDetail: effectiveDetail,
        questions: args?.questions || {},
        timeoutMs: config.timeoutMs,
        signal: exec?.signal
      });
      return { text: JSON.stringify(res, null, 2) };
    }
  }));
}
