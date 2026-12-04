(() => {
  const header = document.querySelector('.site-header');
  const navToggle = document.querySelector('.nav-toggle');
  const navLinks = document.querySelector('.nav-links');

  const onScroll = () => {
    if (!header) return;
    header.classList.toggle('is-scrolled', window.scrollY > 12);
  };
  onScroll();
  window.addEventListener('scroll', onScroll, { passive: true });

  if (navToggle && navLinks) {
    navToggle.addEventListener('click', () => {
      const expanded = navToggle.getAttribute('aria-expanded') === 'true';
      navToggle.setAttribute('aria-expanded', String(!expanded));
      navLinks.classList.toggle('is-open', !expanded);
    });

    navLinks.querySelectorAll('a').forEach((link) => {
      link.addEventListener('click', () => {
        navToggle.setAttribute('aria-expanded', 'false');
        navLinks.classList.remove('is-open');
      });
    });
  }

  // Interactive Phone Stage
  const stageViews = {
    workspace: {
      title: '端侧智能体与多工作区管理',
      desc: '在手机本地直接运行 DeepSeek Harness，实时查看完整推理与工具调用过程，随时浏览目录或新建独立工作区。',
      points: [
        ['执行引擎', '进程内 libnode.so + Python 3.13'],
        ['工作区隔离', '沙箱默认工作区与自定义目录创建'],
        ['交互形态', '流式思考链与文件资源实时预览']
      ]
    },
    drawer: {
      title: '轻量抽屉与系统级运行控制',
      desc: '左侧边缘随时呼出导航抽屉，在智能体、Shell 终端与独立浏览器之间一键切换，实时掌控无线调试与后台保活状态。',
      points: [
        ['无线调试通道', '免 Root 本地 uid 2000 自动化桥接'],
        ['后台长时保活', '支持模拟定位与持续任务防冻结'],
        ['思考胶囊浮窗', '多任务并行时贴边显示运行状态']
      ]
    }
  };

  const stageTabs = document.querySelectorAll('[data-stage-tab]');
  const phoneWorkspace = document.querySelector('[data-phone="workspace"]');
  const phoneDrawer = document.querySelector('[data-phone="drawer"]');
  const stageTitle = document.getElementById('stage-title');
  const stageDesc = document.getElementById('stage-desc');
  const stagePoints = document.getElementById('stage-points');

  const setStage = (key) => {
    const data = stageViews[key];
    if (!data) return;

    stageTabs.forEach((btn) => {
      btn.setAttribute('aria-selected', String(btn.dataset.stageTab === key));
    });

    if (phoneWorkspace && phoneDrawer) {
      phoneWorkspace.classList.toggle('is-secondary', key !== 'workspace');
      phoneDrawer.classList.toggle('is-secondary', key !== 'drawer');
    }

    if (stageTitle) stageTitle.textContent = data.title;
    if (stageDesc) stageDesc.textContent = data.desc;
    if (stagePoints) {
      stagePoints.innerHTML = data.points
        .map(([label, val]) => `<li><strong>${label}</strong><span>${val}</span></li>`)
        .join('');
    }
  };

  stageTabs.forEach((btn) => {
    btn.addEventListener('click', () => setStage(btn.dataset.stageTab));
  });
  if (phoneWorkspace) phoneWorkspace.addEventListener('click', () => setStage('workspace'));
  if (phoneDrawer) phoneDrawer.addEventListener('click', () => setStage('drawer'));

  // Interactive Architecture Layer Focus
  const archLayers = {
    all: {
      title: '三层解耦，全链路留在设备本地',
      desc: '上层由 ArkUI 与 ArkWeb 提供原生交互和画中画体验，中层在单进程内承载 DeepSeek Harness、ToolBridge 与双语言沙箱，底层通过 HarmonyOS NDK 与本地无线调试通道安全调用系统能力。'
    },
    ui: {
      title: 'UI 交互层：ArkUI Stage 模型与多形态承载',
      desc: '覆盖主会话工作区（Index.ets）、DSH 风格右侧抽屉浏览器与迷你画中画（BrowserView / BrowserFloatingPip）、思考胶囊（ThinkingCapsuleManager）、极简侧边抽屉（SideDrawer）与真全屏 Shell 终端。'
    },
    runtime: {
      title: '核心运行时：进程内 DeepSeek Harness + 离线沙箱',
      desc: '通过 dsh_host.cpp 直接加载 libnode.so 启动 DSH 服务，并桥接 swai-tools.mjs、hmos_service 统一原生网关与渐进式 Skills（hmos-calendar / hmos-files）、CPython 3.13（py_sandbox）与 V8 JS 沙箱，支持目录浏览、文件编辑、网页自动化与远程 SSH。'
    },
    system: {
      title: '系统执行底座：免 Root 无线调试与鸿蒙原生 Kit',
      desc: '结合 ShellBridgeService 与本地 HDC 无线调试通道执行 uid 2000 自动化指令；通过 CalendarTool（Calendar Kit）与 PublicFileTool（文件管理 / 图库）直连系统服务，并由动态权限申请与后台保活保障长任务稳定运行。'
    }
  };

  const archTabs = document.querySelectorAll('[data-arch-tab]');
  const archTitle = document.getElementById('arch-detail-title');
  const archDesc = document.getElementById('arch-detail-desc');

  archTabs.forEach((btn) => {
    btn.addEventListener('click', () => {
      const key = btn.dataset.archTab;
      const item = archLayers[key];
      if (!item) return;
      archTabs.forEach((t) => t.setAttribute('aria-selected', String(t === btn)));
      if (archTitle) archTitle.textContent = item.title;
      if (archDesc) archDesc.textContent = item.desc;
    });
  });

  // Copy CLI snippet
  const copyBtn = document.getElementById('copy-cli-btn');
  const cliCode = document.getElementById('cli-code');
  if (copyBtn && cliCode) {
    copyBtn.addEventListener('click', async () => {
      const raw = cliCode.textContent || '';
      const clean = raw
        .split('\n')
        .filter((line) => !line.trim().startsWith('#'))
        .join('\n')
        .trim();
      try {
        await navigator.clipboard.writeText(clean);
        copyBtn.textContent = '已复制';
        setTimeout(() => {
          copyBtn.textContent = '复制命令';
        }, 1600);
      } catch (_err) {
        copyBtn.textContent = '请手动复制';
      }
    });
  }

  // Subtle intersection reveal (keeps above-the-fold always visible)
  const prefersReduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (!prefersReduced && 'IntersectionObserver' in window) {
    document.documentElement.classList.add('js-ready');
    const reveals = document.querySelectorAll('.reveal');
    const io = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            entry.target.classList.remove('is-pending');
            io.unobserve(entry.target);
          }
        });
      },
      { threshold: 0.12 }
    );

    reveals.forEach((el) => {
      const rect = el.getBoundingClientRect();
      if (rect.top > window.innerHeight * 0.92) {
        el.classList.add('is-pending');
        io.observe(el);
      }
    });
  }

  // Sync latest GitHub release tag & direct HAP asset link automatically (with v1.0.4 static fallback)
  const heroVerEl = document.getElementById('hero-release-version');
  const metaVerEl = document.getElementById('release-meta-version');
  const directBtn = document.getElementById('release-direct-download');
  if (typeof fetch === 'function' && (heroVerEl || metaVerEl || directBtn)) {
    fetch('https://api.github.com/repos/shuwei-ai/swai/releases/latest', {
      headers: { Accept: 'application/vnd.github+json' }
    })
      .then((res) => (res.ok ? res.json() : null))
      .then((data) => {
        if (!data || typeof data.tag_name !== 'string' || !data.tag_name) return;
        if (heroVerEl) heroVerEl.textContent = data.tag_name;
        if (metaVerEl) metaVerEl.textContent = data.tag_name;
        if (directBtn && Array.isArray(data.assets)) {
          const hap = data.assets.find(
            (a) => a && typeof a.name === 'string' && a.name.endsWith('.hap') && typeof a.browser_download_url === 'string'
          );
          if (hap) {
            directBtn.href = hap.browser_download_url;
          }
        }
      })
      .catch(() => {});
  }
})();
