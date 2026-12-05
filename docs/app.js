(() => {
  const prefersReduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  // 1. Header scroll & mobile nav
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

  // 2. Living 3D Spatial Star/Node Field Canvas
  const canvas = document.getElementById('hero-canvas');
  if (canvas && canvas.getContext) {
    const ctx = canvas.getContext('2d');
    let width = 0;
    let height = 0;
    let pointerX = 0;
    let pointerY = 0;
    const nodeCount = 54;
    const nodes = [];

    const resize = () => {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      width = canvas.clientWidth;
      height = canvas.clientHeight;
      canvas.width = Math.max(1, Math.floor(width * dpr));
      canvas.height = Math.max(1, Math.floor(height * dpr));
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    };

    const initNodes = () => {
      nodes.length = 0;
      for (let i = 0; i < nodeCount; i++) {
        nodes.push({
          x: (Math.random() - 0.5) * 1.6,
          y: (Math.random() - 0.5) * 1.4,
          z: Math.random() * 1.5 + 0.3,
          vx: (Math.random() - 0.5) * 0.00045,
          vy: (Math.random() - 0.5) * 0.00045
        });
      }
    };

    const drawFrame = () => {
      ctx.clearRect(0, 0, width, height);
      const cx = width * 0.5;
      const cy = height * 0.44;
      const scale = Math.min(width, height) * 0.72;
      const projected = [];

      for (let i = 0; i < nodes.length; i++) {
        const n = nodes[i];
        if (!prefersReduced) {
          n.x += n.vx;
          n.y += n.vy;
          if (n.x > 0.9 || n.x < -0.9) n.vx *= -1;
          if (n.y > 0.8 || n.y < -0.8) n.vy *= -1;
        }
        const depth = 1 / n.z;
        const px = cx + (n.x + pointerX * 0.08 * depth) * scale * depth;
        const py = cy + (n.y + pointerY * 0.06 * depth) * scale * depth;
        const r = Math.max(1.1, Math.min(2.8, 1.9 * depth));
        projected.push({ px, py, r, depth });
      }

      for (let i = 0; i < projected.length; i++) {
        const a = projected[i];
        for (let j = i + 1; j < projected.length; j++) {
          const b = projected[j];
          const dx = a.px - b.px;
          const dy = a.py - b.py;
          const dist = Math.hypot(dx, dy);
          if (dist < 145) {
            const alpha = (1 - dist / 145) * 0.16;
            ctx.strokeStyle = `rgba(56, 189, 248, ${alpha.toFixed(3)})`;
            ctx.lineWidth = 1;
            ctx.beginPath();
            ctx.moveTo(a.px, a.py);
            ctx.lineTo(b.px, b.py);
            ctx.stroke();
          }
        }
      }

      for (let i = 0; i < projected.length; i++) {
        const p = projected[i];
        ctx.fillStyle = `rgba(125, 211, 252, ${Math.min(0.75, 0.28 * p.depth).toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(p.px, p.py, p.r, 0, Math.PI * 2);
        ctx.fill();
      }

      if (!prefersReduced) {
        requestAnimationFrame(drawFrame);
      }
    };

    resize();
    initNodes();
    drawFrame();
    window.addEventListener('resize', resize, { passive: true });
    window.addEventListener(
      'pointermove',
      (e) => {
        pointerX = (e.clientX / Math.max(1, window.innerWidth) - 0.5) * 2;
        pointerY = (e.clientY / Math.max(1, window.innerHeight) - 0.5) * 2;
      },
      { passive: true }
    );
  }

  // 3. Interactive 3D Phone Hardware Stage (Mouse Tilt + Swap)
  const phoneScene = document.getElementById('phone-scene');
  const phoneRig = document.getElementById('phone-rig');
  const stageTabs = document.querySelectorAll('[data-stage-tab]');
  const phoneWorkspace = document.querySelector('[data-phone="workspace"]');
  const phoneDrawer = document.querySelector('[data-phone="drawer"]');

  const setStage = (key) => {
    stageTabs.forEach((btn) => {
      btn.setAttribute('aria-selected', String(btn.dataset.stageTab === key));
    });
    if (phoneRig) {
      phoneRig.classList.toggle('is-swapped', key === 'drawer');
    }
  };

  stageTabs.forEach((btn) => btn.addEventListener('click', () => setStage(btn.dataset.stageTab)));
  if (phoneWorkspace) phoneWorkspace.addEventListener('click', () => setStage('workspace'));
  if (phoneDrawer) phoneDrawer.addEventListener('click', () => setStage('drawer'));

  if (!prefersReduced && phoneScene && phoneRig) {
    phoneScene.addEventListener('pointermove', (e) => {
      const rect = phoneScene.getBoundingClientRect();
      const nx = (e.clientX - rect.left) / rect.width - 0.5;
      const ny = (e.clientY - rect.top) / rect.height - 0.5;
      const rotY = nx * 16;
      const rotX = -ny * 11;
      phoneRig.style.transform = `rotateX(${rotX.toFixed(2)}deg) rotateY(${rotY.toFixed(2)}deg)`;
    });
    phoneScene.addEventListener('pointerleave', () => {
      phoneRig.style.transform = 'rotateX(0deg) rotateY(0deg)';
    });
  }

  // 4. Interactive Use Cases Workbench
  const casesData = {
    music: {
      prompt: '“打开汽水音乐，搜索晴天并播放”',
      desc: '自动启动汽水音乐，定位搜索框输入歌名，在结果中选中目标歌曲并开始播放。',
      steps: [
        ['唤醒目标应用', '通过本地无线调试通道拉起汽水音乐'],
        ['视觉与节点定位', '解析 UI 布局，点击搜索框并输入歌名'],
        ['精准触发播放', '选中匹配曲目，自动开始播放']
      ],
      link: 'https://xhslink.cn/o/7VVzIQj4GAK',
      linkText: '观看小红书真机实测视频 →'
    },
    ads: {
      prompt: '“帮我把汽水音乐的广告看完，领会员”',
      desc: '进入福利页依次播放激励广告，自动识别倒计时与关闭按钮，直到会员奖励到账。',
      steps: [
        ['进入福利页面', '定位看广告领会员入口并触发播放'],
        ['倒计时状态识别', '持续监测广告结束与关闭按钮位置'],
        ['自动闭环领取', '关闭弹窗并循环完成剩余任务']
      ],
      link: 'https://xhslink.cn/o/A69fqmdlujV',
      linkText: '观看小红书真机实测视频 →'
    },
    calendar: {
      prompt: '“查明天下午日程，3 点加个评审提醒”',
      desc: '通过 HarmonyOS Calendar Kit 直接读写系统日历，无需手动切到日历 App。',
      steps: [
        ['直连 Calendar Kit', '经由 hmos_service 网关查询明日日程'],
        ['检测时段冲突', '确认下午 3 点空闲并生成日程参数'],
        ['写入系统提醒', '创建会议日程并通过思考胶囊反馈']
      ],
      link: '',
      linkText: ''
    },
    files: {
      prompt: '“把报告存进系统文档，再看相册最新截图”',
      desc: '依托 PublicFileTool 与 hmos-files 技能，直接对接系统文件管理器与图库。',
      steps: [
        ['导出系统文档', '将工作区文件写入系统 Documents 目录'],
        ['直连系统图库', '按时间索引读取相册最新截图'],
        ['多模态分析处理', '识别图片内容并回传对话结果']
      ],
      link: '',
      linkText: ''
    },
    xhs: {
      prompt: '“把今天的开发记录整理成小红书发出去”',
      desc: '自动提炼标题、正文与话题标签，打开小红书选图填写并完成发布。',
      steps: [
        ['生成图文文案', '自动提炼核心亮点与热门话题标签'],
        ['拉起小红书发帖', '自动选择图库配图并填入标题正文'],
        ['一键完成发布', '校验排版后提交发布']
      ],
      link: '',
      linkText: ''
    },
    wechat: {
      prompt: '“把这篇技术文章排版好，存到公众号草稿箱”',
      desc: '将 Markdown 转换为公众号样式，通过持久化登录态的内置浏览器写入后台草稿。',
      steps: [
        ['自动样式排版', '转换代码块、标题层级与配图布局'],
        ['拉起右侧浏览器', '复用持久化 Cookie 免重复扫码登录'],
        ['同步后台草稿箱', '自动填充标题正文并保存草稿']
      ],
      link: '',
      linkText: ''
    }
  };

  const caseTabs = document.querySelectorAll('[data-case]');
  const casePrompt = document.getElementById('case-prompt');
  const caseDesc = document.getElementById('case-desc');
  const caseTimeline = document.getElementById('case-timeline');
  const caseFoot = document.getElementById('case-foot');

  const setCase = (key) => {
    const item = casesData[key];
    if (!item) return;
    caseTabs.forEach((btn) => btn.setAttribute('aria-selected', String(btn.dataset.case === key)));
    if (casePrompt) casePrompt.textContent = item.prompt;
    if (caseDesc) caseDesc.textContent = item.desc;
    if (caseTimeline) {
      caseTimeline.innerHTML = item.steps
        .map(([title, detail]) => `<li><strong>${title}</strong><span>${detail}</span></li>`)
        .join('');
    }
    if (caseFoot) {
      caseFoot.innerHTML = item.link
        ? `<a class="case-video-link" href="${item.link}" target="_blank" rel="noopener noreferrer">${item.linkText}</a>`
        : '';
    }
  };

  caseTabs.forEach((btn) => btn.addEventListener('click', () => setCase(btn.dataset.case)));

  // 5. Interactive Architecture Layer Switch & Subtle 3D Tilt
  const archLayers = {
    all: {
      title: '三层解耦，全链路留在设备本地',
      desc: 'ArkUI 原生界面、进程内 DSH 运行时与 HarmonyOS 系统能力通过本地通道安全协同。'
    },
    ui: {
      title: 'UI 交互层：ArkUI Stage 多形态承载',
      desc: '主会话工作区、DSH 风格右侧抽屉浏览器、迷你画中画、思考胶囊与真全屏 Shell 终端。'
    },
    runtime: {
      title: '核心运行时：进程内 DeepSeek Harness + 离线沙箱',
      desc: '直接加载 libnode.so，统一桥接 hmos_service 网关、渐进式 Skills、Python 3.13 与 V8 JS 沙箱。'
    },
    system: {
      title: '系统执行底座：免 Root 无线调试 + 鸿蒙原生 Kit',
      desc: '本地 HDC 通道执行跨应用自动化，CalendarTool 与 PublicFileTool 直连系统日历、文件管理与图库。'
    }
  };

  const archTabs = document.querySelectorAll('[data-arch-tab]');
  const archTitle = document.getElementById('arch-detail-title');
  const archDesc = document.getElementById('arch-detail-desc');
  const archCard = document.getElementById('arch-card-3d');

  archTabs.forEach((btn) => {
    btn.addEventListener('click', () => {
      const item = archLayers[btn.dataset.archTab];
      if (!item) return;
      archTabs.forEach((t) => t.setAttribute('aria-selected', String(t === btn)));
      if (archTitle) archTitle.textContent = item.title;
      if (archDesc) archDesc.textContent = item.desc;
    });
  });

  if (!prefersReduced && archCard) {
    archCard.addEventListener('pointermove', (e) => {
      const rect = archCard.getBoundingClientRect();
      const nx = (e.clientX - rect.left) / rect.width - 0.5;
      const ny = (e.clientY - rect.top) / rect.height - 0.5;
      archCard.style.transform = `perspective(1200px) rotateX(${(-ny * 4).toFixed(2)}deg) rotateY(${(nx * 5).toFixed(2)}deg)`;
    });
    archCard.addEventListener('pointerleave', () => {
      archCard.style.transform = 'perspective(1200px) rotateX(0deg) rotateY(0deg)';
    });
  }

  // 6. Copy CLI snippet
  const copyBtn = document.getElementById('copy-cli-btn');
  const cliCode = document.getElementById('cli-code');
  if (copyBtn && cliCode) {
    copyBtn.addEventListener('click', async () => {
      const text = (cliCode.textContent || '').trim();
      try {
        await navigator.clipboard.writeText(text);
        copyBtn.textContent = '已复制';
        setTimeout(() => {
          copyBtn.textContent = '复制命令';
        }, 1600);
      } catch (_err) {
        copyBtn.textContent = '请手动复制';
      }
    });
  }

  // 7. Scroll reveal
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
      { threshold: 0.1 }
    );
    reveals.forEach((el) => {
      const rect = el.getBoundingClientRect();
      if (rect.top > window.innerHeight * 0.92) {
        el.classList.add('is-pending');
        io.observe(el);
      }
    });
  }

  // 8. Auto-sync latest GitHub release tag & HAP download link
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
          // Prefer the main Swai HAP; a release may also carry auxiliary HAPs (e.g. HiSH).
          const isUsable = (a) => a && typeof a.name === 'string' && typeof a.browser_download_url === 'string';
          const hap =
            data.assets.find((a) => isUsable(a) && /^Swai-.*\.hap$/i.test(a.name)) ||
            data.assets.find((a) => isUsable(a) && a.name.endsWith('.hap'));
          if (hap) directBtn.href = hap.browser_download_url;
        }
      })
      .catch(() => {});
  }
})();
