window.__ModuleLoader__.load({
  id: '@swai/dsh-jev',
  factory: (require) => {
    const module = { exports: {} };
    const exports = module.exports;
    Object.defineProperty(exports, Symbol.toStringTag, { value: 'Module' });

    const React = require('react');
    const h = React.createElement;
    const NS = 'settings.swaiJev';
    const zh = {
      title: 'Jev 快速决策',
      description: '火山方舟 System One 多模态（文本 + 截图）UI 自动化加速，与 DeepSeek 主模型并行协同。'
    };
    const en = {
      title: 'Jev Fast Decision',
      description: 'Volcengine Ark System One multimodal (text + screenshot) UI automation accelerator.'
    };

    function JevConfigCard(props) {
      const snap = props.useJevForm((s) => s);
      const setField = props.setField;
      const mutateFields = props.mutateFields;

      const val = (snap && snap.value) || {};
      const secrets = (typeof props.getSecrets === 'function' ? props.getSecrets() : null) || (Array.isArray(snap && snap.secrets) ? snap.secrets : []);
      const hasApiKey = Boolean(val.apiKey) || secrets.some((s) => Array.isArray(s.path) && s.path[0] === 'apiKey' && s.set);

      const [apiKeyDraft, setApiKeyDraft] = React.useState('');
      const [modelDraft, setModelDraft] = React.useState(val.model || 'doubao-seed-2-1-lite-260915');
      const [baseUrlDraft, setBaseUrlDraft] = React.useState(val.baseUrl || 'https://ark.cn-beijing.volces.com/api/v1/systemone');
      const [minConfDraft, setMinConfDraft] = React.useState(String(val.minConfidence ?? 0.75));
      const [maxStepsDraft, setMaxStepsDraft] = React.useState(String(val.maxSteps ?? 6));
      const [saving, setSaving] = React.useState(false);
      const [statusMsg, setStatusMsg] = React.useState('');

      React.useEffect(() => {
        if (val.model) setModelDraft(val.model);
        if (val.baseUrl) setBaseUrlDraft(val.baseUrl);
        if (typeof val.minConfidence === 'number') setMinConfDraft(String(val.minConfidence));
        if (typeof val.maxSteps === 'number') setMaxStepsDraft(String(val.maxSteps));
      }, [val.model, val.baseUrl, val.minConfidence, val.maxSteps]);

      if (props.view === 'summary') {
        return props.t ? props.t('description') : zh.description;
      }

      const enabled = Boolean(val.enabled);
      const includeScreenshot = val.includeScreenshot !== false;
      const imageDetail = val.imageDetail === 'high' ? 'high' : 'low';

      const saveField = async (key, nextVal, okText) => {
        setSaving(true);
        setStatusMsg('');
        try {
          const ok = await setField(key, nextVal);
          setStatusMsg(ok ? (okText || '已保存') : '保存失败');
        } catch (err) {
          setStatusMsg('保存异常: ' + (err && err.message ? err.message : String(err)));
        } finally {
          setSaving(false);
        }
      };

      const saveAllTextFields = async () => {
        setSaving(true);
        setStatusMsg('');
        try {
          const ops = [];
          if (apiKeyDraft.trim().length > 0) {
            ops.push({ op: 'set', path: ['apiKey'], value: apiKeyDraft.trim() });
          }
          if (modelDraft.trim().length > 0) {
            ops.push({ op: 'set', path: ['model'], value: modelDraft.trim() });
          }
          if (baseUrlDraft.trim().length > 0) {
            ops.push({ op: 'set', path: ['baseUrl'], value: baseUrlDraft.trim() });
          }
          const confNum = Number.parseFloat(minConfDraft);
          if (Number.isFinite(confNum)) {
            ops.push({ op: 'set', path: ['minConfidence'], value: Math.max(0.7, Math.min(0.99, confNum)) });
          }
          const stepsNum = Number.parseInt(maxStepsDraft, 10);
          if (Number.isFinite(stepsNum)) {
            ops.push({ op: 'set', path: ['maxSteps'], value: Math.max(1, Math.min(15, stepsNum)) });
          }
          if (ops.length > 0) {
            const ok = await mutateFields(ops);
            if (ok && apiKeyDraft.trim().length > 0) {
              setApiKeyDraft('');
            }
            setStatusMsg(ok ? '已保存并生效' : '保存失败');
          } else {
            setStatusMsg('无变更');
          }
        } catch (err) {
          setStatusMsg('保存失败: ' + (err && err.message ? err.message : String(err)));
        } finally {
          setSaving(false);
        }
      };

      const inputStyle = {
        width: '100%',
        height: '36px',
        padding: '0 12px',
        borderRadius: '8px',
        border: '0.5px solid var(--dsw-alias-border-l4, rgba(0,0,0,0.14))',
        background: 'var(--dsw-alias-bg-layer-3, transparent)',
        color: 'var(--dsw-alias-label-primary, inherit)',
        fontSize: '13px',
        boxSizing: 'border-box',
        outline: 'none'
      };

      const panelStyle = {
        borderRadius: '12px',
        background: 'var(--dsw-alias-bg-module-platform, rgba(127,127,127,0.06))',
        padding: '4px 16px',
        display: 'flex',
        flexDirection: 'column'
      };

      const rowStyle = (withBorder) => ({
        display: 'flex',
        flexDirection: 'column',
        gap: '6px',
        padding: '12px 0',
        borderTop: withBorder ? '0.5px solid var(--dsw-alias-border-l2, rgba(0,0,0,0.08))' : 'none'
      });

      const switchBtnStyle = (on) => ({
        width: '40px',
        height: '22px',
        borderRadius: '11px',
        border: 'none',
        padding: '2px',
        cursor: 'pointer',
        background: on ? 'var(--dsw-alias-state-business-primary, #2563eb)' : 'var(--dsw-alias-border-l4, rgba(127,127,127,0.35))',
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: on ? 'flex-end' : 'flex-start',
        flexShrink: 0
      });

      const knobStyle = {
        width: '18px',
        height: '18px',
        borderRadius: '9px',
        background: '#ffffff'
      };

      return h('div', { style: { display: 'flex', flexDirection: 'column', gap: '16px' } },
        h('div', { style: panelStyle },
          // Enable toggle
          h('div', { style: { ...rowStyle(false), flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' } },
            h('div', { style: { display: 'flex', flexDirection: 'column', gap: '2px', paddingRight: '12px' } },
              h('div', { style: { fontSize: '14px', fontWeight: 500, color: 'var(--dsw-alias-label-primary)' } }, '启用 Jev 多模态快速决策'),
              h('div', { style: { fontSize: '12px', color: 'var(--dsw-alias-label-tertiary)' } }, '开启后自动启用 ui_auto 快思考闭环；关闭则走默认主模型链路')
            ),
            h('button', {
              type: 'button',
              disabled: saving,
              style: switchBtnStyle(enabled),
              onClick: () => saveField('enabled', !enabled, !enabled ? '已启用 Jev 加速' : '已关闭 Jev 加速')
            }, h('span', { style: knobStyle }))
          ),

          // API Key (secret)
          h('div', { style: rowStyle(true) },
            h('div', { style: { display: 'flex', alignItems: 'center', justifyContent: 'space-between' } },
              h('span', { style: { fontSize: '13px', fontWeight: 500, color: 'var(--dsw-alias-label-primary)' } }, '火山方舟 Ark API Key'),
              h('span', { style: { fontSize: '12px', color: hasApiKey ? '#16a34a' : 'var(--dsw-alias-label-tertiary)' } }, hasApiKey ? '已配置密钥' : '未配置')
            ),
            h('input', {
              type: 'password',
              value: apiKeyDraft,
              placeholder: hasApiKey ? '已安全保存（重新输入可覆盖）' : '输入 ARK_API_KEY',
              style: inputStyle,
              onChange: (e) => setApiKeyDraft(e.target.value)
            })
          ),

          // Model ID
          h('div', { style: rowStyle(true) },
            h('span', { style: { fontSize: '13px', fontWeight: 500, color: 'var(--dsw-alias-label-primary)' } }, '决策模型 ID'),
            h('input', {
              type: 'text',
              value: modelDraft,
              placeholder: 'doubao-seed-2-1-lite-260915',
              style: inputStyle,
              onChange: (e) => setModelDraft(e.target.value)
            })
          ),

          // Base URL
          h('div', { style: rowStyle(true) },
            h('span', { style: { fontSize: '13px', fontWeight: 500, color: 'var(--dsw-alias-label-primary)' } }, 'System One API 地址'),
            h('input', {
              type: 'text',
              value: baseUrlDraft,
              placeholder: 'https://ark.cn-beijing.volces.com/api/v1/systemone',
              style: inputStyle,
              onChange: (e) => setBaseUrlDraft(e.target.value)
            })
          ),

          // Multimodal screenshot toggle
          h('div', { style: { ...rowStyle(true), flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' } },
            h('div', { style: { display: 'flex', flexDirection: 'column', gap: '2px', paddingRight: '12px' } },
              h('div', { style: { fontSize: '13px', fontWeight: 500, color: 'var(--dsw-alias-label-primary)' } }, '附带当前屏幕截图（多模态）'),
              h('div', { style: { fontSize: '12px', color: 'var(--dsw-alias-label-tertiary)' } }, '并发采集文本控件树与屏幕截图一起发给 System One')
            ),
            h('button', {
              type: 'button',
              disabled: saving,
              style: switchBtnStyle(includeScreenshot),
              onClick: () => saveField('includeScreenshot', !includeScreenshot)
            }, h('span', { style: knobStyle }))
          ),

          // Image detail + thresholds
          h('div', { style: { ...rowStyle(true), flexDirection: 'row', gap: '10px' } },
            h('div', { style: { flex: 1, display: 'flex', flexDirection: 'column', gap: '6px' } },
              h('span', { style: { fontSize: '12px', color: 'var(--dsw-alias-label-secondary)' } }, '截图精细度'),
              h('select', {
                value: imageDetail,
                style: inputStyle,
                onChange: (e) => saveField('imageDetail', e.target.value)
              },
                h('option', { value: 'low' }, '低 (快)'),
                h('option', { value: 'high' }, '高 (清)')
              )
            ),
            h('div', { style: { flex: 1, display: 'flex', flexDirection: 'column', gap: '6px' } },
              h('span', { style: { fontSize: '12px', color: 'var(--dsw-alias-label-secondary)' } }, '最低置信度'),
              h('input', {
                type: 'text',
                value: minConfDraft,
                style: inputStyle,
                onChange: (e) => setMinConfDraft(e.target.value)
              })
            ),
            h('div', { style: { flex: 1, display: 'flex', flexDirection: 'column', gap: '6px' } },
              h('span', { style: { fontSize: '12px', color: 'var(--dsw-alias-label-secondary)' } }, '最大步数'),
              h('input', {
                type: 'text',
                value: maxStepsDraft,
                style: inputStyle,
                onChange: (e) => setMaxStepsDraft(e.target.value)
              })
            )
          )
        ),

        h('div', { style: { display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: '12px' } },
          h('span', { style: { fontSize: '12px', color: 'var(--dsw-alias-label-tertiary)' } }, statusMsg),
          h('button', {
            type: 'button',
            disabled: saving,
            onClick: saveAllTextFields,
            style: {
              height: '36px',
              padding: '0 20px',
              borderRadius: '10px',
              border: 'none',
              background: 'var(--dsw-alias-label-primary, #111827)',
              color: 'var(--dsw-alias-bg-base, #ffffff)',
              fontSize: '13px',
              fontWeight: 500,
              cursor: 'pointer'
            }
          }, saving ? '保存中...' : '保存配置')
        )
      );
    }

    const inject = ['slots', 'locale', 'configForms'];

    function apply(ctx) {
      const t = ctx.locale.bind(NS);
      ctx.effect(() => ctx.locale.register(NS, { zh, en }), 'swai-jev: dictionaries');
      const form = ctx.configForms.get('swai-jev');
      ctx.effect(
        () => ctx.configForms.whileServed(['swai-jev'], () =>
          ctx.slots.inject('plugins.item', () =>
            ctx.slots.register({
              name: 'plugins.item',
              id: 'swai-jev',
              order: 25,
              label: () => t('title'),
              locale: NS,
              inject: () => ({
                hooks: { jevForm: form },
                getSecrets: () => {
                  const view = form && form.mirror && typeof form.mirror.getSnapshot === 'function'
                    ? form.mirror.getSnapshot().view
                    : null;
                  const row = view && Array.isArray(view.namespaces)
                    ? view.namespaces.find((n) => n && n.ns === 'swai-jev')
                    : null;
                  return Array.isArray(row && row.secrets) ? row.secrets : [];
                },
                setField: (key, value) => form.set(key, value),
                mutateFields: (ops) => form.mutate(ops)
              })
            }, JevConfigCard)
          )
        ),
        'swai-jev: plugin manager page'
      );
    }

    exports.NS = NS;
    exports.inject = inject;
    exports.apply = apply;
    return module.exports;
  },
  meta: () => ({ stylesheets: {} })
});
