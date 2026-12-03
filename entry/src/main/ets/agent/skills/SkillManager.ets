/*
 * SkillManager: Manages the discovery, lifecycle, and DSH native skills directory sync
 * for Swai Agent Skills on HarmonyOS NEXT.
 * Stores all SKILL.md bundles directly inside `${filesDir}/workspace/.dsh/skills/` so
 * @deepseek-ai/dsh-skill-filesystem and @deepseek-ai/dsh-tool-skill discover and hot-reload them automatically.
 */
import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';
import hilog from '@ohos.hilog';
import { BridgeController } from '../../common/BridgeController';
import { Skill } from './types';
import { SkillParser } from './SkillParser';

const DOMAIN: number = 0x0001;
const TAG: string = 'SkillManager';
const LEGACY_SKILLS_DIR = '/data/local/tmp/skills';
const DEFAULT_DSH_SKILLS_DIR = '/data/storage/el2/base/haps/entry/files/workspace/.dsh/skills';

const BUILTIN_SKILL_NAMES: string[] = [
  'openharmony-diag',
  'hmos-app-control',
  'hmos-network-helper',
  'hmos-ui-automation',
  'wechat-ui-automation',
  'baoyu-post-to-wechat',
  'hmos-calendar',
  'hmos-files'
];

function escapeXml(str: string): string {
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

export const DEFAULT_BUILTIN_SKILLS: Skill[] = [
  {
    name: 'openharmony-diag',
    description: 'OpenHarmony 设备与系统服务状态深度诊断技能。基于官方调测工具（hidumper, hilog, param, power-shell）排查系统状态、窗口图层、进程内存/CPU占用、系统属性与崩溃故障。',
    filePath: `${DEFAULT_DSH_SKILLS_DIR}/openharmony-diag/SKILL.md`,
    baseDir: `${DEFAULT_DSH_SKILLS_DIR}/openharmony-diag`,
    isBuiltin: true
  },
  {
    name: 'hmos-app-control',
    description: 'OpenHarmony 应用管理与能力自动化调度工具。基于官方 aa（Ability助手）与 bm（包管理器）实现应用安装/卸载、生命周期调度、包信息查询与多开分身支持。',
    filePath: `${DEFAULT_DSH_SKILLS_DIR}/hmos-app-control/SKILL.md`,
    baseDir: `${DEFAULT_DSH_SKILLS_DIR}/hmos-app-control`,
    isBuiltin: true
  },
  {
    name: 'hmos-network-helper',
    description: 'OpenHarmony 端侧网络请求、路由排查与 API 调试指南。核心规则：系统终端基于 toybox 没有安装 curl 或 wget，所有网络请求必须使用原生 fetch 工具。',
    filePath: `${DEFAULT_DSH_SKILLS_DIR}/hmos-network-helper/SKILL.md`,
    baseDir: `${DEFAULT_DSH_SKILLS_DIR}/hmos-network-helper`,
    isBuiltin: true
  },
  {
    name: 'hmos-ui-automation',
    description: '基于原生 ui 工具（dumpLayout @ref/id/pagePath、视觉锚点、ROI 裁剪 OCR、run_sequence）与 capture_screen 的 HarmonyOS NEXT 跨应用自动化操作技能；支持通过 ui_skill_save 沉淀新 UI 技能。',
    filePath: `${DEFAULT_DSH_SKILLS_DIR}/hmos-ui-automation/SKILL.md`,
    baseDir: `${DEFAULT_DSH_SKILLS_DIR}/hmos-ui-automation`,
    isBuiltin: true
  },
  {
    name: 'wechat-ui-automation',
    description: '面向 HarmonyOS NEXT 原生微信（com.tencent.wechat）的 UI 自动化操作技能：处理分身弹窗选择打开方式、搜索联系人、查看会话摘要、切换 微信/通讯录/发现/我 页面、发送消息及严格的风控/资金停手边界。',
    filePath: `${DEFAULT_DSH_SKILLS_DIR}/wechat-ui-automation/SKILL.md`,
    baseDir: `${DEFAULT_DSH_SKILLS_DIR}/wechat-ui-automation`,
    isBuiltin: true
  },
  {
    name: 'baoyu-post-to-wechat',
    description: '基于内置 ArkWeb 浏览器与 CDP 自动化协议的微信公众号（订阅号/服务号）文章排版与草稿自动发布技能。支持 Markdown 自动转为精美内联样式 HTML、智能填写标题/作者/摘要，并直接将文章保存到微信公众号草稿箱。使用触发词："发布公众号"、"post to wechat"、"微信公众号"、"公众号草稿"。',
    filePath: `${DEFAULT_DSH_SKILLS_DIR}/baoyu-post-to-wechat/SKILL.md`,
    baseDir: `${DEFAULT_DSH_SKILLS_DIR}/baoyu-post-to-wechat`,
    isBuiltin: true
  },
  {
    name: 'hmos-calendar',
    description: 'HarmonyOS NEXT 原生系统日历与日程管理技能（基于 Calendar Kit）。通过统一网关 hmos_service(service="calendar") 实现日历账户管理与日程的查询、创建、批量添加、修改、删除、重复日程展开与提醒设置。触发词："创建日程"、"添加日程"、"查日程"、"明天有什么安排"、"修改日程"、"删除日程"、"日历提醒"。',
    filePath: `${DEFAULT_DSH_SKILLS_DIR}/hmos-calendar/SKILL.md`,
    baseDir: `${DEFAULT_DSH_SKILLS_DIR}/hmos-calendar`,
    isBuiltin: true
  },
  {
    name: 'hmos-files',
    description: 'HarmonyOS NEXT 系统「文件管理」与「图库」打通技能（基于 CoreFileKit DOWNLOAD 模式与 MediaLibraryKit）。通过统一网关 hmos_service(service="files") 直接向系统文件管理可见目录（Download/<包名>/）写入文本、Markdown、文档、图片与二进制文件，支持将图片/视频保存到系统图库相册、另存为自定义目录及从文件管理/相册导入文件。触发词："保存到手机"、"导出文件"、"文件管理"、"存到下载目录"、"保存图片到相册"、"存到图库"、"导入文件"。',
    filePath: `${DEFAULT_DSH_SKILLS_DIR}/hmos-files/SKILL.md`,
    baseDir: `${DEFAULT_DSH_SKILLS_DIR}/hmos-files`,
    isBuiltin: true
  }
];

export class SkillManager {
  private static instance: SkillManager = new SkillManager();

  private context: common.Context | null = null;
  private skillsDir: string = DEFAULT_DSH_SKILLS_DIR;
  private skills: Skill[] = [...DEFAULT_BUILTIN_SKILLS];

  static getInstance(): SkillManager {
    return SkillManager.instance;
  }

  private ensureDirRecursive(dirPath: string): void {
    const clean = dirPath.replace(/\/+$/, '');
    if (!clean) {
      return;
    }
    const parts = clean.split('/').filter(p => p.length > 0);
    let current = clean.startsWith('/') ? '' : '.';
    for (let i = 0; i < parts.length; i++) {
      current = `${current}/${parts[i]}`;
      try {
        if (!fs.accessSync(current)) {
          fs.mkdirSync(current);
        }
      } catch (_e) {
        try {
          fs.mkdirSync(current);
        } catch (_e2) {
          // ignore if concurrently created
        }
      }
    }
  }

  private writeFileIfChanged(filePath: string, content: string): void {
    try {
      if (fs.accessSync(filePath)) {
        const existing = fs.readTextSync(filePath);
        if (existing === content) {
          return;
        }
      }
    } catch (_e) {
      // ignore and write fresh
    }
    const file = fs.openSync(filePath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, content);
    } finally {
      fs.closeSync(file);
    }
  }

  private formatSkillMarkdown(name: string, description: string, markdownBody: string): string {
    const safeName = JSON.stringify(name);
    const safeDesc = JSON.stringify(description.trim().replace(/\s+/g, ' '));
    return `---
name: ${safeName}
description: ${safeDesc}
---

${markdownBody.trim()}
`;
  }

  async init(context: common.Context): Promise<void> {
    this.context = context;
    const filesDir = context.filesDir || '/data/storage/el2/base/haps/entry/files';
    // Store skills inside workspace/.dsh/skills so DSH's @deepseek-ai/dsh-skill-filesystem watches them natively
    this.skillsDir = `${filesDir}/workspace/.dsh/skills`;

    try {
      this.ensureDirRecursive(this.skillsDir);
      await this.ensureDefaultSkills();
      await this.migrateLegacyCustomSkills();
      await this.reloadSkills();
      hilog.info(DOMAIN, TAG, 'SkillManager initialized with %{public}d skills at %{public}s', this.skills.length, this.skillsDir);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to initialize SkillManager: %{public}s', JSON.stringify(err));
    }
  }

  private async migrateLegacyCustomSkills(): Promise<void> {
    try {
      const findRes = await BridgeController.getInstance().exec(
        `find '${LEGACY_SKILLS_DIR}' -maxdepth 2 -name 'SKILL.md' 2>/dev/null`,
        '',
        6
      );
      if (!findRes.ok || !findRes.output) {
        return;
      }
      const files = findRes.output.split('\n').map(l => l.trim()).filter(l => l.length > 0);
      for (let i = 0; i < files.length; i++) {
        const legacyPath = files[i];
        const parts = legacyPath.split('/');
        const folderName = parts.length >= 2 ? parts[parts.length - 2] : '';
        if (!folderName || BUILTIN_SKILL_NAMES.includes(folderName)) {
          continue;
        }
        const targetDir = `${this.skillsDir}/${folderName}`;
        const targetFile = `${targetDir}/SKILL.md`;
        try {
          if (fs.accessSync(targetFile)) {
            continue;
          }
        } catch (_e) {
          // continue migration
        }
        const catRes = await BridgeController.getInstance().exec(`cat '${legacyPath}'`, '', 5);
        if (catRes.ok && catRes.output && catRes.output.trim().length > 0) {
          this.ensureDirRecursive(targetDir);
          this.writeFileIfChanged(targetFile, catRes.output);
        }
      }
    } catch (_err) {
      // Best-effort migration only
    }
  }

  getSkills(): Skill[] {
    return [...this.skills];
  }

  getSkillsDirectory(): string {
    return this.skillsDir;
  }

  getSkillByName(name: string): Skill | undefined {
    return this.skills.find(s => s.name === name);
  }

  /**
   * Reloads skills from workspace/.dsh/skills via native @ohos.file.fs.
   */
  async reloadSkills(): Promise<void> {
    const loaded: Map<string, Skill> = new Map();
    for (const b of DEFAULT_BUILTIN_SKILLS) {
      loaded.set(b.name, {
        name: b.name,
        description: b.description,
        filePath: `${this.skillsDir}/${b.name}/SKILL.md`,
        baseDir: `${this.skillsDir}/${b.name}`,
        isBuiltin: true
      });
    }

    try {
      if (fs.accessSync(this.skillsDir)) {
        const entries = fs.listFileSync(this.skillsDir);
        for (let i = 0; i < entries.length; i++) {
          const entryName = entries[i];
          const baseDir = `${this.skillsDir}/${entryName}`;
          const filePath = `${baseDir}/SKILL.md`;
          try {
            if (!fs.accessSync(filePath)) {
              continue;
            }
            const content = fs.readTextSync(filePath);
            if (content && content.length > 0) {
              const isBuiltin = BUILTIN_SKILL_NAMES.includes(entryName);
              const skill = SkillParser.parse(content, filePath, baseDir, isBuiltin);
              if (skill) {
                loaded.set(skill.name, skill);
              }
            }
          } catch (_entryErr) {
            // Skip unreadable entry
          }
        }
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Error scanning skills in %{public}s: %{public}s', this.skillsDir, JSON.stringify(e));
    }

    this.skills = Array.from(loaded.values());
  }

  /**
   * Formats the active visible skills into the official Pi <available_skills> XML format.
   * Injected dynamically into the legacy AgentSession System Prompt.
   */
  formatSkillsForPrompt(fileReadTool: 'read' | 'bash' = 'read'): string {
    const visibleSkills = this.skills.filter(s => !s.disableModelInvocation);
    if (visibleSkills.length === 0) {
      return '';
    }

    const lines: string[] = [
      '\n\nThe following skills provide specialized instructions for specific tasks.',
      fileReadTool === 'read'
        ? 'Use the read tool to load a skill\'s file when the task matches its description.'
        : 'Use bash to load a skill\'s file when the task matches its description.',
      'When a skill file references a relative path, resolve it against the skill directory (parent of SKILL.md / dirname of the path) and use that absolute path in tool commands.',
      '',
      '<available_skills>'
    ];

    for (const skill of visibleSkills) {
      lines.push('  <skill>');
      lines.push(`    <name>${escapeXml(skill.name)}</name>`);
      lines.push(`    <description>${escapeXml(skill.description)}</description>`);
      lines.push(`    <location>${escapeXml(skill.filePath)}</location>`);
      lines.push('  </skill>');
    }
    lines.push('</available_skills>');

    return lines.join('\n');
  }

  /**
   * Creates a new custom skill in workspace/.dsh/skills so DSH picks it up live.
   */
  async createSkill(name: string, description: string, markdownBody: string): Promise<boolean> {
    const sanitizedName = name.trim().toLowerCase().replace(/[^a-z0-9_-]/g, '-').replace(/^-+|-+$/g, '');
    if (!sanitizedName || !description.trim()) {
      return false;
    }

    const targetDir = `${this.skillsDir}/${sanitizedName}`;
    const targetFile = `${targetDir}/SKILL.md`;
    const fullContent = this.formatSkillMarkdown(sanitizedName, description, markdownBody);

    try {
      this.ensureDirRecursive(targetDir);
      this.writeFileIfChanged(targetFile, fullContent);
      await this.reloadSkills();
      return true;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'Failed to create skill %{public}s: %{public}s', sanitizedName, JSON.stringify(e));
      return false;
    }
  }

  /**
   * Deletes a custom skill from workspace/.dsh/skills.
   */
  async deleteSkill(name: string): Promise<boolean> {
    const sanitizedName = name.trim();
    const targetDir = `${this.skillsDir}/${sanitizedName}`;
    try {
      if (fs.accessSync(targetDir)) {
        fs.rmdirSync(targetDir);
      }
      await this.reloadSkills();
      return true;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'Failed to delete skill %{public}s: %{public}s', sanitizedName, JSON.stringify(e));
      return false;
    }
  }

  /**
   * Ensures default high-value HarmonyOS NEXT & WeChat skills are installed in workspace/.dsh/skills.
   */
  async ensureDefaultSkills(): Promise<void> {
    // 1. openharmony-diag
    await this.installBuiltinSkill(
      'openharmony-diag',
      'OpenHarmony 设备与系统服务状态深度诊断技能。基于官方调测工具（hidumper, hilog, param, power-shell）排查系统状态、窗口图层、进程内存/CPU占用、系统属性与崩溃故障。',
      `# OpenHarmony 设备与服务状态诊断指南（官方调测规范）

当用户需要排查系统问题、崩溃、图层或资源占用时，请遵循以下标准流程：

## 1. 窗口与图层诊断 (hidumper)
\`\`\`bash
hidumper -l
hidumper -s WindowManagerService -a '-a' | head -n 60
hidumper -s RenderService -a "fps" 2>/dev/null || true
\`\`\`

## 2. 日志检索与实时诊断 (hilog)
- 必须使用 \`hilog -x\` 非阻塞模式，直接执行 \`hilog\` 会永久挂起：
\`\`\`bash
hilog -x -P <pid> | tail -n 50
hilog -x -T <tag> | tail -n 50
\`\`\`

## 3. 内存与进程资源诊断
- 进程内存：\`hidumper --mem <pid>\`
- 系统资源：\`top -b -n 1\` 或 \`hidumper --cpu\`
- 进程存活：\`pidof <bundleName>\`

## 4. 系统属性 (param) 与崩溃日志 (faultlog)
\`\`\`bash
param get const.product.model
param get const.build.version
ls -lt /data/log/faultlog/temp/ | head -n 15
\`\`\`
`
    );

    // 2. hmos-app-control
    await this.installBuiltinSkill(
      'hmos-app-control',
      'OpenHarmony 应用管理与能力自动化调度工具。基于官方 aa（Ability助手）与 bm（包管理器）实现应用安装/卸载、生命周期调度、包信息查询与多开分身支持。',
      `# OpenHarmony 应用包管理与调度指南（官方调测规范）

## 1. 包管理器 (bm) 与包名发现
- 切勿猜测 Android 包名（例如鸿蒙支付宝为 \`com.alipay.mobile.client\`，小红书为 \`com.xingin.xhs_hos\`，美团为 \`com.sankuai.hmeituan\`，淘宝为 \`com.taobao.taobao4hmos\`）。
- 推荐直接调用 \`ui(action="list_apps", contains_text="...")\` 或在 bash 执行：
\`\`\`bash
bm dump -a | grep -i <keyword>
bm dump -n <bundleName> | grep -o '"mainAbility":"[^"]\\+"' | head -n 1
\`\`\`

## 2. Ability 助手 (aa)
\`\`\`bash
# 启动应用主身（-u 100 优先指定主用户，若仍出现「选择打开方式」弹窗则用 ui 点击主实例）
aa start -a EntryAbility -b <bundleName> -u 100
# 强制停止应用
aa force-stop <bundleName>
\`\`\`
- 禁止使用 \`aa start -A ohos.want.action.viewData\` 打开外部浏览器访问网页，所有网页任务请用内置 \`browser_*\` 工具。
`
    );

    // 3. hmos-network-helper
    await this.installBuiltinSkill(
      'hmos-network-helper',
      'OpenHarmony 端侧网络请求、路由排查与 API 调试指南。核心规则：系统终端基于 toybox 没有安装 curl 或 wget，所有网络请求必须使用原生 fetch 工具。',
      `# OpenHarmony 网络请求与环境指南

## 1. 关键约束
- 设备终端没有 \`curl\` 或 \`wget\`，所有 HTTP/HTTPS 请求请调用原生 \`fetch\` 工具。

## 2. 网络状态排查
\`\`\`bash
ifconfig
netstat -rn
\`\`\`
`
    );

    // 4. hmos-ui-automation (rewritten around actual Swai ui + capture_screen + ui_skill_save stack)
    await this.installBuiltinSkill(
      'hmos-ui-automation',
      '基于原生 ui 工具（dumpLayout @ref/id/pagePath、视觉锚点、ROI 裁剪 OCR、run_sequence）与 capture_screen 的 HarmonyOS NEXT 跨应用自动化操作技能；支持通过 ui_skill_save 沉淀新 UI 技能。',
      `# HarmonyOS NEXT UI 自动化操作规范

## 入口
- 优先调用 \`ui(action="list_apps", contains_text="...")\` 确认目标应用的真实鸿蒙包名（\`bundleName\`）与 \`mainAbility\`，禁止凭经验猜测 Android 包名。
- 调用 \`ui(action="launch_app", bundle_name="...", ability_name="EntryAbility")\` 启动目标应用；多开分身应用若弹出系统「选择打开方式」底部面板，直接点击其中目标应用主项。

## 步骤
1. **读界面与判断页面**：先调用 \`ui(action="dump_tree", bundle_name="...")\`。重点查看返回头部：
   - \`App:\`（当前真实包名）
   - \`Page:\`（鸿蒙页面路由 \`pagePath\`，例如 \`pages/WechatAppPage\`、\`entry/RootPage\`）
   - \`TreeQuality:\`（\`full\` / \`sparse\` / \`empty\`）
   - 优先使用 \`@ref\`（如 \`ref: "@4"\`）或稳定的组件 \`id\` 进行 \`find_and_click\`，比纯文本更抗误触。
2. **鸿蒙特有图标与无标签容器处理**：
   - 鸿蒙界面大量顶部图标使用 \`SymbolGlyph\` 或 \`Image\`（无 \`text\`）；优先使用 \`ui(action="click_anchor", anchor="search"|"back"|"more"|"chat_input"|"voice_toggle"|"send")\`。
   - 对可点击复合容器，\`dump_tree\` 已自动聚合内部子文本到 \`desc\` 中。
3. **TreeQuality 降级策略（绝不盲目重复 dump_tree）**：
   - 若 \`TreeQuality\` 为 \`sparse\` 或 \`empty\`（自绘视图 / Canvas / 游戏 / 部分弹窗），\`dump_tree\` 会自动附带**按目标窗口 ROI 裁剪的 CoreVision OCR** 结果，直接依据 OCR 文字与中心坐标点击。
   - 若仍缺图标位置或需要整体视觉确认，调用 \`capture_screen\` 查看画面后用 \`ui(action="click_point", x=..., y=...)\`。
4. **文本输入与多步加速**：
   - 一律用 \`ui(action="input_text", ...)\`（底层走 \`uitest uiInput\` 支持中文，自动支持 \`clear_first\` 与 \`auto_send\`）；禁止用 \`uinput -K -t\` 输入中文，禁止用 \`read\` 读取截图文件。
   - 对确定的多步流程，用 \`ui(action="run_sequence", steps=[...])\` 在本地一次流水线执行完，大幅减少轮次耗时。
5. **沉淀可复用 UI 技能**：
   - 完成一次多步跨应用流程后，调用 \`ui_skill_save(mode="inspect_trace")\` 读取已脱敏的真实步骤（已自动抹除用户输入原文），再用 \`ui_skill_save(mode="save", ...)\` 沉淀为五段式技能保存到 \`.dsh/skills/\`。

## 容易出错的地方
- **分屏视角混淆**：\`launch_app\` 默认尝试上下分屏。所有带坐标的操作与 \`ocr\` 均已按当前目标窗口边界隔离，仍应核对 \`App:\` 是否已经切回目标应用（或从 \`com.ohos.sceneboard\` 弹窗进入）。
- **NO_EFFECT 不得连点**：工具返回 \`[ACTION EFFECT]: NO_EFFECT\` 时，严禁重复点击完全相同的坐标；应重新 \`dump_tree\` 检查 \`@ref\` / 窗口变化，或改用 \`click_anchor\` / \`ocr\` / \`swipe\`。
- **风控节奏 Apps**：对标记 \`pace=careful\` 的应用（如微信 \`com.tencent.wechat\`、小红书 \`com.xingin.xhs_hos\`、支付宝 \`com.alipay.mobile.client\`），宿主会自动插入 \`450-850ms\` 随机节流；不要并发高频点击或高速翻页。

## 怎样算办成（核实证据）
- 每步均核对动作后返回的 \`App:\`、\`Page:\` 与 \`[Post-Action Screen State]\` 中的真实控件或文本变化，禁止仅凭“点击返回成功”宣布任务完成。
- 目标结果必须在页面元素文本或 \`capture_screen\` 画面中可见（例如提示词出现、列表出现新条目、页面切换至目标 \`pagePath\`）。

## 什么时候停下交给用户
- 涉及付款、转账、红包、下单结算、删除重要数据、更改账号密码或实名信息；
- 出现登录扫码、短信/图形验证码、安全键盘或防截屏黑屏保护页（\`TreeQuality: empty\` 且截图/OCR 均为空白）；
- 用户未明确授权对外发送消息/公开发布内容前的最终确认。
`
    );

    // 5. wechat-ui-automation (calibrated against live HarmonyOS NEXT device layout inspection)
    await this.installBuiltinSkill(
      'wechat-ui-automation',
      '面向 HarmonyOS NEXT 原生微信（com.tencent.wechat）的 UI 自动化操作技能：处理分身弹窗选择打开方式、搜索联系人、查看会话摘要、切换 微信/通讯录/发现/我 页面、发送消息及严格的风控/资金停手边界。',
      `# 微信 (HarmonyOS NEXT) UI 自动化操作技能

## 入口
- 包名：\`com.tencent.wechat\`，入口 Ability：\`EntryAbility\`（主框架实测 \`pagePath: pages/WechatAppPage\`）。
- 启动命令：\`ui(action="launch_app", bundle_name="com.tencent.wechat", ability_name="EntryAbility")\`（默认自动处理分身弹窗并点击第 1 个主「微信」）。
- **多开分身默认策略**：若手机装有多个微信（「微信」与「微信1」），系统可能弹出底部「选择打开方式」面板：
  - \`launch_app\` 默认（\`clone_index=0\`）会自动点击**第 1 个「微信」**直接进入主微信，无需停下询问用户；
  - 仅当用户明确要求“用微信1/小号/分身”时传 \`clone_index=1\`；
  - 若在后续界面看到该面板且尚未自动关闭，直接点击第 1 个 \`text="微信"\` 项（\`index=0\`）即可。

## 步骤
### 场景 A：切换底部主标签（微信 / 通讯录 / 发现 / 我）
1. 在 \`pages/WechatAppPage\` 上查看底部标签文本节点（实测底部 \`Text\` 标签为 \`微信\`、\`通讯录\`、\`发现\`、\`我\`），或查看顶部导航标题 \`id="WeTopNavigationBarCenterTitle_..."\` 判断当前所在标签页。
2. 调用 \`ui(action="find_and_click", bundle_name="com.tencent.wechat", text="<目标标签名>")\` 切换。

### 场景 B：搜索联系人 / 群聊并查看或发送消息
1. 若目标会话在当前列表不可见，调用 \`ui(action="click_anchor", bundle_name="com.tencent.wechat", anchor="search")\` 点击右上角放大镜（实测微信顶部搜索/加号多为无文本 \`SymbolGlyph\`/\`Image\` 图标）。
2. 调用 \`ui(action="input_text", bundle_name="com.tencent.wechat", content="<联系人或群名>", clear_first=true)\` 输入检索词。
3. 在搜索结果中用 \`dump_tree(bundle_name="com.tencent.wechat")\` 查看结果项，优先使用 \`@ref\` 点击**列表结果项**（而非输入框本身）；若列表文字缺失，改用 \`ui(action="ocr", bundle_name="com.tencent.wechat")\` 按 OCR 行坐标点击。
4. 进入会话后，先核对顶部导航栏标题（\`WeTopNavigationBarCenterTitle_...\`）确认为目标联系人/群名：
   - **只读汇总**：读取列表可见文本 / OCR 文字，必要时适度 \`swipe(direction="down"|"up")\` 翻看；注意 \`pace=careful\` 不要高速连刷。
   - **发送消息（须在用户明确要求发给谁和发什么之后）**：先点击 \`click_anchor(anchor="chat_input")\`（若页面显示「按住 说话」，先点 \`click_anchor(anchor="voice_toggle")\` 切回键盘）；再调用 \`input_text(content="<消息正文>", auto_send=false)\`，**先确认草稿无误、再确认是否已获发送授权**，然后点击 \`发送\`（或 \`auto_send=true\`）。

### 场景 C：进入朋友圈或小程序
- 点击底部 \`发现\` → 点击 \`朋友圈\`（右上角相机按钮通常为无文字 \`SymbolGlyph\`/\`Image\`）；小程序入口优先通过顶部搜索框搜索进入。

## 容易出错的地方
- **只看文字会漏掉大量图标**：实测鸿蒙微信主框架约 170+ 节点中仅有约 13 个带 \`clickable=true\`、大量图标使用 \`SymbolGlyph\` 与嵌套 \`Stack\`/\`Row\`/\`Column\`；优先借助聚合描述、\`@ref\` 与 \`click_anchor\`。
- **输入框为 \`RichEditor\`**：未聚焦前在常规 \`TextInput\` 筛选里可能不显示，使用 \`anchor="chat_input"\` 或 \`input_text\` 自动识别。
- **搜索结果防误点输入框**：搜索词与结果联系人名字相同，务必选择列表项（\`@ref\` 或非输入框节点），避免点回顶部搜索框。
- **分身识别**：如遇「选择打开方式」弹窗，默认选第 1 个主微信（无角标），勿点带 \`iconMark\` 的分身项（除非用户明确要求）。
- **防风控节流（\`pace=careful\`）**：\`UiTool\` 对 \`com.tencent.wechat\` 已启用 \`450-850ms\` 自动动作节流；长列表浏览时适度停顿。

## 怎样算办成（核实证据）
- 切换页面：顶部标题 \`WeTopNavigationBarCenterTitle_...\`（或页面 \`pagePath\`）已变为目标名称。
- 发送消息：底部输入框已清空（不再残留待发草稿），且消息区顶部/最新可见文本或 OCR 中已出现本次发出的消息内容。
- 汇总/查询：向用户陈述的内容全部来自实际读取到的节点文本、OCR 结果或 \`capture_screen\` 观察到的内容，未猜测未展示的消息。

## 什么时候停下交给用户
- 任何**微信支付、发红包、转账、收款确认**页面；
- **首次向外部联系人/群发送重要、不可撤回或敏感内容前**（若用户仅要求“起草”或目标联系人名称存在多个相似候选如同名好友/群，必须停下确认）；
- 遇到登录扫码、滑块风控验证、账号安全提示、或密码/验证弹窗。
`
    );

    // 6. baoyu-post-to-wechat
    await this.installBuiltinSkill(
      'baoyu-post-to-wechat',
      '基于内置 ArkWeb 浏览器与 CDP 自动化协议的微信公众号（订阅号/服务号）文章排版与草稿自动发布技能。支持 Markdown 自动转为精美内联样式 HTML、智能填写标题/作者/摘要，并直接将文章保存到微信公众号草稿箱。使用触发词："发布公众号"、"post to wechat"、"微信公众号"、"公众号草稿"。',
      `# 微信公众号文章排版与草稿发布指南（ArkWeb CDP 自动化版）

当用户需要撰写文章并发布到微信公众号（订阅号/服务号）草稿箱时，请遵循以下流程：

## 1. 核心发布工具：\`wechat_render_article\` & \`wechat_post_draft\`
优先使用 DSH 工具 \`wechat_post_draft\`（或旧会话 \`browser(action="wechat_publish")\`）完成端侧自动化排版与草稿保存：
- **严禁使用 bash 执行 \`aa start -A ohos.want.action.viewData\` 打开外置浏览器**；所有网页交互与草稿保存均由内置 ArkWeb CDP 完成。
- 如果公众号未登录，提示用户在内置「浏览器」视图中微信扫码登录一次，Cookie 会话会自动持久化。
`
    );

    // 7. hmos-calendar (HarmonyOS NEXT Calendar Kit progressive skill via hmos_service gateway)
    await this.installBuiltinSkill(
      'hmos-calendar',
      'HarmonyOS NEXT 原生系统日历与日程管理技能（基于 Calendar Kit）。通过统一网关 hmos_service(service="calendar") 实现日历账户管理与日程的查询、创建、批量添加、修改、删除、重复日程展开与提醒设置。触发词："创建日程"、"添加日程"、"查日程"、"明天有什么安排"、"修改日程"、"删除日程"、"日历提醒"。',
      `# HarmonyOS NEXT 系统日历与日程管理指南（Calendar Kit）

所有系统日历与日程管理操作统一通过原生网关工具 \`hmos_service\` 调用（底层直连 ArkTS \`@kit.CalendarKit\`）：
\`\`\`json
{
  "service": "calendar",
  "action": "<action>",
  "params": { ... }
}
\`\`\`
**严禁**为了创建或修改日程去启动系统日历 App 做模拟点击，除非需要查看其他应用创建的非本应用日程（见下方权限作用域说明）。

---

## 1. 支持的 Action 与参数契约

### A. 日历账户管理
1. **\`list_calendars\`**：查询全部可见日历账户（含默认日历与自建日历）。
   - \`params\`: \`{}\`
2. **\`create_calendar\`**：创建自定义日历账户（如工作、学习计划）。
   - \`params\`: \`{ "name": "swai-work", "display_name": "工作计划", "calendar_type": "local", "enable_reminder": true, "color": "#0A59F7" }\`
   - \`calendar_type\` 可选：\`local\`（默认）、\`email\`、\`birthday\`、\`caldav\`、\`subscribed\`。
3. **\`update_calendar_config\`**：修改日历提醒开关或颜色。
   - \`params\`: \`{ "calendar_id": 2, "enable_reminder": true, "color": "#FF6B00" }\`（也可用 \`calendar_name\`）。
4. **\`delete_calendar\`**：删除指定自定义日历账户（默认系统日历受保护禁止删除）。
   - \`params\`: \`{ "calendar_id": 2 }\` 或 \`{ "calendar_name": "swai-work" }\`

### B. 日程管理（CRUD）
5. **\`query_events\`**：查询日程（不传 \`calendar_id\` 时自动汇总所有可见日历）。
   - \`params\`:
     - \`start_time\` / \`end_time\`：推荐传带时区 ISO-8601（如 \`"2026-12-04T00:00:00+08:00"\`）、\`"YYYY-MM-DD HH:mm"\` 或毫秒时间戳；
     - \`expand_recurring\`：布尔值，默认 \`true\`（当同时指定 \`start_time\` 与 \`end_time\` 时优先调用 \`queryEventInstances\` 展开重复日程的每个实例）；
     - \`title\`：按标题关键词过滤；
     - \`event_ids\`：按日程 ID 数组过滤；
     - \`calendar_id\` / \`calendar_name\`：可选，限定单个日历。
6. **\`add_event\`**：创建单条日程并返回 \`eventId\`（默认写入系统默认日历并同步显示到系统日历 App）。
   - \`params\`:
     - \`title\`（必填）：日程标题；
     - \`start_time\`（必填）：开始时间（ISO-8601 或毫秒时间戳）；
     - \`end_time\`（可选）：结束时间，不填默认普通日程 +1 小时、全天日程 +24 小时；
     - \`reminder_minutes\`（强烈建议显式填写）：距开始前提前提醒分钟数数组，例如 \`[15]\`（提前 15 分钟）、\`[0]\`（准时提醒）、\`[15, 60]\`；**不传该字段则系统日历默认不提醒**；
     - \`event_type\`：\`"normal"\`（普通日程，默认）或 \`"important"\`（重要日/纪念日）；
     - \`is_all_day\`：是否全天日程（布尔值）；
     - \`is_lunar\`：是否农历日程（布尔值）；
     - \`location\`：地点字符串（如 \`"3楼会议室A"\`）或对象 \`{ "location": "...", "longitude": 116.3, "latitude": 39.9 }\`；
     - \`description\`：备注/议程详情；
     - \`time_zone\`：默认 \`"Asia/Shanghai"\`；
     - \`attendees\`：参会人数组 \`[{ "name": "张三", "email": "zhangsan@example.com", "role": "participant" }]\`；
     - \`recurrence\`：重复规则对象 \`{ "frequency": "daily"|"weekly"|"monthly"|"yearly", "interval": 1, "count": 10, "expire": "2026-12-31T23:59:59+08:00", "days_of_week": [1, 3, 5] }\`；
     - \`calendar_id\` / \`calendar_name\`：可选目标日历。
7. **\`add_events\`**：批量创建多条日程。
   - \`params\`: \`{ "calendar_id"?: 1, "events": [ { "title": "...", "start_time": "...", ... }, ... ] }\`
8. **\`update_event\`**：修改已有日程（ArkTS 侧自动执行「先读后合并」，未传入的字段保持原值不丢失）。
   - \`params\`: \`{ "event_id": 101, "title"?: "...", "start_time"?: "...", "end_time"?: "...", "reminder_minutes"?: [30], ... }\`
9. **\`delete_event\`**：删除单条或批量日程。
   - \`params\`: \`{ "event_id": 101 }\` 或 \`{ "event_ids": [101, 102] }\`
10. **\`edit_event_ui\`**：拉起系统日历原生新建界面并预填字段，交由用户可视化编辑确认。
   - \`params\`: 同 \`add_event\`。

---

## 2. 标准执行流程（SOP）

1. **准确换算相对时间**：
   - 用户说「明天下午 3 点」「下周一上午」「今晚 8 点半」时，务必先对照系统当前日期时间（东八区 \`+08:00\`）换算为精确的 ISO-8601 时间字符串（例如 \`"2026-12-04T15:00:00+08:00"\`），不要猜测年份或星期。
2. **创建日程前检查冲突与提醒**：
   - 创建会议/重要日程前，先调用 \`query_events\` 查看目标时间段是否已有冲突日程；若有冲突，如实提醒用户。
   - 只要用户提到「提醒我」或未明确说「不要提醒」，默认设置 \`reminder_minutes: [15]\`（若用户指定如「提前半小时」「到点提醒」，对应设为 \`[30]\` 或 \`[0]\`）。
   - 除非用户明确要求创建「生日/纪念日/重要日」，否则一律使用 \`event_type: "normal"\`。
3. **修改与删除先查 ID**：
   - 修改或删除日程前，先用 \`query_events\` 查出准确的 \`event_id\` 与日程标题/时间，核对无误后再操作。
4. **验证并简明回执**：
   - 创建/修改成功后，向用户清晰反馈：日程标题、本地起止时间、提醒设置、所属日历及 \`eventId\`。

---

## 3. 权限作用域与异常处理

- **首次调用动态授权**：首次操作会触发系统「允许 Swai 访问日历」弹窗；若返回 \`201 (Permission denied)\`，请引导用户在「系统设置 → 应用 → Swai → 权限 → 日历」中开启读写权限，或使用 \`edit_event_ui\` 跳转系统日历界面创建。
- **普通日历权限作用域（\`READ_CALENDAR\` / \`WRITE_CALENDAR\`）**：
  - Swai 创建的日程会自动同步显示在手机「系统日历」App 中并正常触发系统提醒；
  - 受 HarmonyOS 安全沙箱限制，普通权限下 \`query_events\` 仅返回 Swai 本身写入的日程（默认日历及自建日历），**无法直接读取用户在系统日历手动创建或其他三方 App 写入的日程**。若用户发现某条他手动建的日程未被查到，应清晰说明该权限边界（如需查看，可询问用户是否改用 \`ui\` 打开系统日历查看）。

---

## 4. 停手确认边界

- **删除操作必须二次确认**：执行 \`delete_event\`（尤其是批量 \`event_ids\` 删除）或 \`delete_calendar\` 前，若用户未在当前轮次明确列出待删具体日程，应先查询列出目标条目并向用户确认后再执行删除。
`
    );

    // 8. hmos-files (HarmonyOS NEXT System File Manager & Gallery bridge via hmos_service gateway)
    await this.installBuiltinSkill(
      'hmos-files',
      'HarmonyOS NEXT 系统「文件管理」与「图库」打通技能（基于 CoreFileKit DOWNLOAD 模式与 MediaLibraryKit）。通过统一网关 hmos_service(service="files") 直接向系统文件管理可见目录（Download/<包名>/）写入文本、Markdown、文档、图片与二进制文件，支持将图片/视频保存到系统图库相册、另存为自定义目录及从文件管理/相册导入文件。触发词："保存到手机"、"导出文件"、"文件管理"、"存到下载目录"、"保存图片到相册"、"存到图库"、"导入文件"。',
      `# HarmonyOS NEXT 系统「文件管理」与「图库」读写指南

应用私有工作区（\`workspace/\`）仅供 AI 内部临时脚本与代码处理，**系统「文件管理」无法看到私有沙箱**。  
只要用户需要把文本、文档、表格、图片或任意生成物保存到手机且在系统「文件管理」或「图库」中可见，统一调用原生网关工具 \`hmos_service\`：
\`\`\`json
{
  "service": "files",
  "action": "<action>",
  "params": { ... }
}
\`\`\`
**严禁**用 \`bash\` 强写 \`/storage/media/100/local/files/...\`（既依赖无线调试，又不会刷新系统文件管理与图库索引）。

---

## 1. 三种存储场景怎么选

1. **写入文本 / Markdown / 文档 / 图片文件到系统「文件管理」（默认主力，免弹窗静默连写）**：
   - 使用 \`write_text\` / \`export_file\` / \`write_binary\`；
   - 底层走官方 \`DocumentViewPicker(DocumentPickerMode.DOWNLOAD)\`，自动写入系统公共目录 \`Download/com.shuwei.shellbridge/\`（支持自动建子目录如 \`notes/\`、\`images/\`）；
   - 用户可在手机 **「文件管理 → 浏览 → 我的手机 → Download → com.shuwei.shellbridge（Swai）」** 实时查看、分享或导出，且卸载 App 后文件保留。
2. **保存图片 / 视频直接进系统「图库/相册」**：
   - 使用 \`save_to_gallery\`（底层走 \`photoAccessHelper.showAssetsCreationDialog\`，免受限权限）；
   - 系统会弹出一次原生保存确认框，用户点击允许后立即进入「图库」相册并刷新索引（方便微信/小红书发图）。
3. **另存到用户指定的任意目录 / 从手机导入文件到工作区**：
   - 另存为：\`save_as\`（拉起系统目录选择器）；
   - 导入外部文件/图片给 AI 分析：\`pick_files\`（自动拷贝到 \`workspace/imports/\`）。

---

## 2. 支持的 Action 与参数契约

1. **\`get_public_dir\`**：初始化并查看系统文件管理公共目录路径与顶层文件列表。
   - \`params\`: \`{}\`
2. **\`write_text\`**：向系统文件管理公共目录直接写入 UTF-8 文本（\`.txt\` / \`.md\` / \`.json\` / \`.csv\` / \`.html\` 等）。
   - \`params\`: \`{ "path": "notes/会议纪要.md", "content": "# 标题\\n...", "append": false }\`
3. **\`read_text\`**：读取公共目录中的文本文件。
   - \`params\`: \`{ "path": "notes/会议纪要.md", "max_chars": 12000 }\`
4. **\`export_file\` / \`write_binary\`**：把沙箱已生成的文件（如 Python \`PIL\` 生成的图片、下载的 PDF/音频）或 Base64 二进制直接写入公共目录。
   - 拷贝沙箱文件：\`{ "source_path": "poster.png", "dest_path": "images/poster.png" }\`
   - 直接写 Base64：\`{ "dest_path": "images/qr.png", "base64": "data:image/png;base64,..." }\`
5. **\`list_files\`**：浏览公共目录或子目录中的文件。
   - \`params\`: \`{ "subpath": "", "recursive": false }\`
6. **\`delete_file\`**：删除公共目录中的文件或子目录（严禁删除根目录）。
   - \`params\`: \`{ "path": "notes/old.txt", "recursive": false }\`
7. **\`save_to_gallery\`**：将图片或视频保存到系统「图库」相册（支持单张、批量或 Base64）。
   - 单张/批量：\`{ "source_path": "poster.png" }\` 或 \`{ "source_paths": ["a.png", "b.jpg"] }\`
   - Base64 直存：\`{ "base64": "...", "filename": "chart.png" }\`
8. **\`save_as\`**：拉起系统「另存为」界面让用户任选目标目录。
   - \`params\`: \`{ "source_path": "report.pdf", "filename": "季度报告.pdf" }\`（也支持直接传 \`content\` 或 \`base64\`）
9. **\`pick_files\`**：拉起系统文件管理器或相册选择器，将用户选中的文件拷贝导入 \`workspace/imports/\` 供后续分析。
   - 选文档：\`{ "mode": "document", "max_count": 5, "suffixes": [".pdf", ".txt", ".md"] }\`
   - 选图片/视频：\`{ "mode": "photo", "media_type": "image", "max_count": 5 }\`

---

## 3. 标准操作规范（SOP）

1. **先生产、再落盘公共目录**：
   - 如需用 Python \`PIL\` / \`matplotlib\` 生成图表或海报，先通过 \`offline_code\` 生成到私有 \`workspace/\`（如 \`output/chart.png\`），再调用 \`hmos_service(service="files", action="export_file", ...)\` 写入系统文件管理；若用户明确希望「存到相册/图库」，再调用 \`save_to_gallery\`（也可以两处都存，按用户意图选择）。
2. **清晰告知用户去哪里找文件**：
   - 每次写入成功后，务必把返回的 \`fileManagerLocation\`（即 **「文件管理 → 浏览 → 我的手机 → Download → com.shuwei.shellbridge/...」**）或「系统图库」清晰告知用户，避免用户只看到沙箱路径找不到文件。
3. **删除前二次确认**：
   - 调用 \`delete_file\`（尤其 \`recursive: true\` 删除目录）前，若用户未在当前轮明确点名待删路径，须先 \`list_files\` 核对并向用户确认。
`
    );
  }

  private async installBuiltinSkill(name: string, description: string, body: string): Promise<void> {
    const targetDir = `${this.skillsDir}/${name}`;
    const targetFile = `${targetDir}/SKILL.md`;
    const fullContent = this.formatSkillMarkdown(name, description, body);

    try {
      this.ensureDirRecursive(targetDir);
      this.writeFileIfChanged(targetFile, fullContent);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to install builtin skill %{public}s: %{public}s', name, JSON.stringify(e));
    }
  }
}
