/*
 * SideDrawer: HarmonyOS NEXT Native Navigation Drawer (ClashBox Inspired).
 * Uses grey-surface + white-card grouping, native SymbolGlyph icons,
 * system semantic colors, and native bindMenu/Toggle controls.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

import hilog from '@ohos.hilog';
import { LengthMetrics, promptAction, SymbolGlyphModifier } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { AgentConfigStore } from '../agent/AgentConfigStore';
import { RemoteBashTool } from '../agent/tools/RemoteBashTool';
import { RemoteServerConfig } from '../agent/types';
import { BackgroundKeepAliveManager, KeepAliveMode } from '../service/BackgroundKeepAliveManager';
import { ThinkingCapsuleManager } from '../window/ThinkingCapsuleManager';
import {
  DebugPhaseUiCopy,
  getDebugPhaseSummary,
  HdcDebugPhase
} from '../common/HdcDebugState';

@Component
struct SideDrawerNavRow {
  @Prop symbolIcon: Resource = $r('sys.symbol.house_fill');
  @Prop label: string = '';
  @Prop isSelected: boolean = false;
  onClickItem?: () => void = undefined;

  build() {
    Row({ space: 12 }) {
      SymbolGlyph(this.symbolIcon)
        .fontSize(20)
        .fontColor([this.isSelected ? $r('sys.color.icon_emphasize') : $r('sys.color.icon_secondary')])
        .renderingStrategy(SymbolRenderingStrategy.MULTIPLE_OPACITY)

      Text(this.label)
        .fontSize(15)
        .fontWeight(this.isSelected ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.isSelected ? $r('sys.color.icon_emphasize') : $r('sys.color.font_primary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(48)
    .padding({ left: 12, right: 12 })
    .borderRadius(14)
    .backgroundColor(this.isSelected ? 'rgba(10, 89, 247, 0.08)' : Color.Transparent)
    .clickEffect({ level: ClickEffectLevel.LIGHT })
    .onClick(() => {
      if (this.onClickItem) {
        this.onClickItem();
      }
    })
  }
}

@Component
export struct SideDrawer {
  @Prop @Watch('onDrawerOpenChange') isOpen: boolean = false;
  @Prop shellConnected: boolean = false;
  @Prop dshReady: boolean = false;
  @Prop debugPhase: HdcDebugPhase = 'checking';
  @Prop debugPort: number = 0;
  @Prop @Watch('onCurrentActivePageChange') currentActivePage: string = 'dsh'; // 'console' | 'dsh' | 'browser'
  @State private activePage: string = 'dsh';
  @State private showKeepAliveMenu: boolean = false;
  @State private showRemoteSshSheet: boolean = false;
  @State private remoteEnabled: boolean = false;
  @State private remoteHost: string = '';
  @State private remotePort: string = '22';
  @State private remoteUser: string = '';
  @State private remotePassword: string = '';
  @State private remoteWorkDir: string = '';
  @State private remoteTesting: boolean = false;
  @State private remoteTestResult: string = '';
  @StorageProp('bgKeepAliveMode') bgKeepAliveMode: KeepAliveMode = 'location';
  @StorageProp('bgKeepAliveActive') bgKeepAliveActive: boolean = false;
  @StorageProp('bgKeepAliveStatusText') bgKeepAliveStatusText: string = '准备启动';
  @StorageProp('thinkingCapsuleEnabled') thinkingCapsuleEnabled: boolean = true;
  @StorageProp('thinkingCapsuleSurface') thinkingCapsuleSurface: string = '待命就绪';
  @StorageProp('appUpdateShowBadge') appUpdateShowBadge: boolean = false;

  onClose?: () => void = undefined;
  onSelectPage?: (page: 'console' | 'dsh' | 'browser') => void = undefined;
  onOpenUrl?: (url: string) => void = undefined;
  onOpenDebugGuide?: () => void = undefined;
  onOpenAbout?: () => void = undefined;

  private getEffectivePhase(): HdcDebugPhase {
    return this.shellConnected ? 'connected' : this.debugPhase;
  }

  private getDebugSummary(): DebugPhaseUiCopy {
    return getDebugPhaseSummary(this.getEffectivePhase(), this.debugPort);
  }

  private getStatusDotColor(): ResourceColor {
    const phase = this.getEffectivePhase();
    if (phase === 'connected') {
      return $r('sys.color.confirm');
    }
    if (phase === 'auth_rejected') {
      return $r('sys.color.warning');
    }
    if (phase === 'checking' || phase === 'awaiting_auth') {
      return $r('sys.color.icon_emphasize');
    }
    return $r('sys.color.alert');
  }

  private getStatusTextColor(): ResourceColor {
    const phase = this.getEffectivePhase();
    if (phase === 'connected') {
      return $r('sys.color.font_secondary');
    }
    if (phase === 'auth_rejected') {
      return $r('sys.color.warning');
    }
    if (phase === 'checking' || phase === 'awaiting_auth') {
      return $r('sys.color.icon_emphasize');
    }
    return $r('sys.color.alert');
  }

  private getKeepAliveModeLabel(mode: KeepAliveMode): string {
    switch (mode) {
      case 'location':
        return '模拟定位';
      case 'dataTransfer':
        return '模拟下载';
      case 'taskKeeping':
        return '任务保持';
      case 'off':
      default:
        return '关闭';
    }
  }

  private loadRemoteSshState(): void {
    const cfg = AgentConfigStore.getInstance().getRemoteConfig();
    this.remoteEnabled = cfg.enabled;
    this.remoteHost = cfg.host;
    this.remotePort = cfg.port > 0 ? `${cfg.port}` : '22';
    this.remoteUser = cfg.username;
    this.remotePassword = cfg.password;
    this.remoteWorkDir = cfg.defaultWorkDir;
  }

  private buildRemoteConfig(): RemoteServerConfig {
    const existing = AgentConfigStore.getInstance().getRemoteConfig();
    const parsedPort = parseInt(this.remotePort.trim(), 10);
    return {
      enabled: this.remoteEnabled,
      host: this.remoteHost.trim(),
      port: !Number.isNaN(parsedPort) && parsedPort > 0 && parsedPort <= 65535 ? parsedPort : 22,
      username: this.remoteUser.trim(),
      password: this.remotePassword,
      privateKeyPem: existing.privateKeyPem,
      defaultWorkDir: this.remoteWorkDir.trim(),
      expectedFingerprint: existing.expectedFingerprint
    };
  }

  private async testRemoteSsh(): Promise<void> {
    const cfg = this.buildRemoteConfig();
    if (!cfg.host || !cfg.username || (!cfg.password && !cfg.privateKeyPem)) {
      this.remoteTestResult = '请先填写 Host、用户名及密码';
      return;
    }
    this.remoteTesting = true;
    this.remoteTestResult = '正在连接...';
    try {
      const res = await RemoteBashTool.testConnection(cfg);
      if (res.ok) {
        const line = (res.output ?? '').trim().split('\n')[0] || '连接成功';
        this.remoteTestResult = `连接成功: ${line}`;
      } else {
        this.remoteTestResult = `连接失败: ${res.error || 'Exit ' + res.exitCode}`;
      }
    } catch (err) {
      this.remoteTestResult = `连接异常: ${err}`;
    } finally {
      this.remoteTesting = false;
    }
  }

  private async saveRemoteSsh(): Promise<void> {
    const ctx = getContext(this) as common.Context;
    await AgentConfigStore.getInstance().saveRemoteConfig(ctx, this.buildRemoteConfig());
    promptAction.showToast({ message: this.remoteEnabled ? '远程 SSH / HiSH 配置已保存' : '已关闭远程 SSH' });
    this.showRemoteSshSheet = false;
  }

  @Builder
  RemoteSshSheet() {
    Column({ space: 12 }) {
      Column({ space: 2 }) {
        Text('本地 Linux / 远程 SSH')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_primary'))
        Text('启用后 AI 可通过 remote_bash 执行 apk / pip / npm / git 等命令')
          .fontSize(12)
          .fontColor($r('sys.color.font_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ right: 44 })

      Row() {
        Text('启用远程 SSH')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
          .layoutWeight(1)

        Toggle({ type: ToggleType.Switch, isOn: this.remoteEnabled })
          .onChange((isOn: boolean) => {
            this.remoteEnabled = isOn;
          })
      }
      .width('100%')

      if (this.remoteEnabled) {
        Button('一键预填 HiSH 本地 Linux (127.0.0.1:2222)')
          .width('100%')
          .height(36)
          .fontSize(13)
          .backgroundColor('#f0fdf4')
          .fontColor('#166534')
          .border({ width: 1, color: '#bbf7d0' })
          .borderRadius(10)
          .onClick(() => {
            this.remoteHost = '127.0.0.1';
            this.remotePort = '2222';
            this.remoteUser = 'root';
            this.remoteWorkDir = '/root';
            if (!this.remotePassword) {
              this.remotePassword = 'swai123';
            }
            this.remoteTestResult = '';
          })

        Row({ space: 8 }) {
          TextInput({ text: this.remoteHost, placeholder: 'Host / IP (如 127.0.0.1)' })
            .fontSize(14)
            .layoutWeight(1)
            .onChange((v: string) => { this.remoteHost = v; })
          TextInput({ text: this.remotePort, placeholder: '2222' })
            .type(InputType.Number)
            .fontSize(14)
            .width(80)
            .onChange((v: string) => { this.remotePort = v; })
        }
        .width('100%')

        Row({ space: 8 }) {
          TextInput({ text: this.remoteUser, placeholder: '用户名 (如 root)' })
            .fontSize(14)
            .layoutWeight(1)
            .onChange((v: string) => { this.remoteUser = v; })
          TextInput({ text: this.remoteWorkDir, placeholder: '工作目录 (如 /root)' })
            .fontSize(14)
            .layoutWeight(1)
            .onChange((v: string) => { this.remoteWorkDir = v; })
        }
        .width('100%')

        TextInput({ text: this.remotePassword, placeholder: 'SSH 密码 (如 swai123)' })
          .type(InputType.Password)
          .fontSize(14)
          .width('100%')
          .onChange((v: string) => { this.remotePassword = v; })

        if (this.remoteTestResult.length > 0) {
          Text(this.remoteTestResult)
            .fontSize(12)
            .fontColor(this.remoteTestResult.startsWith('连接成功') ? '#166534' : '#b91c1c')
            .width('100%')
            .maxLines(3)
        }

        Button(this.remoteTesting ? '正在测试 SSH 连接...' : '测试 SSH 连接')
          .width('100%')
          .height(40)
          .fontSize(14)
          .enabled(!this.remoteTesting)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .fontColor($r('sys.color.font_primary'))
          .borderRadius(12)
          .onClick(() => {
            this.testRemoteSsh();
          })
      }

      Button('保存配置')
        .width('100%')
        .height(44)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .borderRadius(12)
        .onClick(() => {
          this.saveRemoteSsh();
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 28 })
  }

  private isTabletOr2in1(): boolean {
    return deviceInfo.deviceType === 'tablet' || deviceInfo.deviceType === '2in1';
  }

  aboutToAppear() {
    this.activePage = this.currentActivePage;
  }

  onCurrentActivePageChange() {
    hilog.info(0x3F00, 'SideDrawer', 'currentActivePage changed to: %{public}s', this.currentActivePage);
    this.activePage = this.currentActivePage;
  }

  onDrawerOpenChange() {
    if (this.isOpen) {
      hilog.info(0x3F00, 'SideDrawer', 'drawer opened, syncing activePage=%{public}s from currentActivePage=%{public}s', this.activePage, this.currentActivePage);
      this.activePage = this.currentActivePage;
    } else {
      this.showKeepAliveMenu = false;
    }
  }

  @Builder
  KeepAliveModeMenu() {
    Menu() {
      MenuItem({ content: '后台保活模式' })
        .contentFont({ size: 13, weight: FontWeight.Medium })
        .contentFontColor($r('sys.color.font_secondary'))
        .enabled(false)

      MenuItem({
        content: '模拟定位',
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.compass_circle'))
          .fontColor([$r('sys.color.icon_primary')]),
        symbolEndIcon: this.bgKeepAliveMode === 'location'
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontColor([$r('sys.color.icon_emphasize')])
          : undefined
      })
        .contentFont({ size: 15 })
        .contentFontColor(this.bgKeepAliveMode === 'location' ? $r('sys.color.icon_emphasize') : $r('sys.color.font_primary'))
        .onClick(() => {
          BackgroundKeepAliveManager.getInstance().setMode('location');
          this.showKeepAliveMenu = false;
        })

      MenuItem({
        content: '模拟下载',
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.circle_and_arrow_down'))
          .fontColor([$r('sys.color.icon_primary')]),
        symbolEndIcon: this.bgKeepAliveMode === 'dataTransfer'
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontColor([$r('sys.color.icon_emphasize')])
          : undefined
      })
        .contentFont({ size: 15 })
        .contentFontColor(this.bgKeepAliveMode === 'dataTransfer' ? $r('sys.color.icon_emphasize') : $r('sys.color.font_primary'))
        .onClick(() => {
          BackgroundKeepAliveManager.getInstance().setMode('dataTransfer');
          this.showKeepAliveMenu = false;
        })

      if (this.isTabletOr2in1()) {
        MenuItem({
          content: '任务保持',
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.lock_filled_arrow_counterclockwise'))
            .fontColor([$r('sys.color.icon_primary')]),
          symbolEndIcon: this.bgKeepAliveMode === 'taskKeeping'
            ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontColor([$r('sys.color.icon_emphasize')])
            : undefined
        })
          .contentFont({ size: 15 })
          .contentFontColor(this.bgKeepAliveMode === 'taskKeeping' ? $r('sys.color.icon_emphasize') : $r('sys.color.font_primary'))
          .onClick(() => {
            BackgroundKeepAliveManager.getInstance().setMode('taskKeeping');
            this.showKeepAliveMenu = false;
          })
      }

      MenuItem({
        content: '关闭',
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.nosign'))
          .fontColor([$r('sys.color.icon_secondary')]),
        symbolEndIcon: this.bgKeepAliveMode === 'off'
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontColor([$r('sys.color.icon_emphasize')])
          : undefined
      })
        .contentFont({ size: 15 })
        .contentFontColor(this.bgKeepAliveMode === 'off' ? $r('sys.color.icon_emphasize') : $r('sys.color.font_secondary'))
        .onClick(() => {
          BackgroundKeepAliveManager.getInstance().setMode('off');
          this.showKeepAliveMenu = false;
        })
    }
    .menuItemDivider({
      color: $r('sys.color.comp_divider'),
      strokeWidth: LengthMetrics.vp(0.5),
      startMargin: LengthMetrics.vp(12),
      endMargin: LengthMetrics.vp(12)
    })
    .borderRadius(20)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 1. Semi-transparent Backdrop
      if (this.isOpen) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0, 0, 0, 0.35)')
          .onClick(() => {
            if (this.onClose) {
              this.onClose();
            }
          })
          .animation({ duration: 240, curve: Curve.EaseInOut })
      }

      // 2. Sliding Drawer Panel (HarmonyOS grey-surface + white-card architecture)
      Column() {
        // Header: App Identity + Native Circular Close Button
        Row({ space: 12 }) {
          Row({ space: 10 }) {
            Image($r('app.media.startIcon'))
              .width(38)
              .height(38)
              .borderRadius(10)

            Column({ space: 3 }) {
              Text('Swai')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('sys.color.font_primary'))

              Row({ space: 5 }) {
                Circle({ width: 6, height: 6 })
                  .fill(this.getStatusDotColor())
                Text(this.getDebugSummary().headerText)
                  .fontSize(11)
                  .fontColor($r('sys.color.font_secondary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .layoutWeight(1)
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            if (this.onOpenDebugGuide) {
              this.onOpenDebugGuide();
            }
          })

          Button({ type: ButtonType.Circle, stateEffect: true }) {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(17)
              .fontColor([$r('sys.color.icon_primary')])
          }
          .width(34)
          .height(34)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            if (this.onClose) {
              this.onClose();
            }
          })
        }
        .width('100%')
        .padding({ left: 18, right: 16, top: 52, bottom: 16 })
        .alignItems(VerticalAlign.Center)

        // Scrollable Grouped Content (Spring edge effect, ClashBox List pattern)
        List({ space: 12 }) {
          // Group 1: Core Navigation Card
          ListItem() {
            Column({ space: 2 }) {
              SideDrawerNavRow({
                symbolIcon: $r('sys.symbol.message_on_message_fill'),
                label: 'Swai 智能体',
                isSelected: this.activePage === 'dsh',
                onClickItem: () => {
                  this.activePage = 'dsh';
                  if (this.onSelectPage) {
                    this.onSelectPage('dsh');
                  }
                }
              })

              SideDrawerNavRow({
                symbolIcon: $r('sys.symbol.doc_plaintext'),
                label: 'Shell 终端',
                isSelected: this.activePage === 'console',
                onClickItem: () => {
                  this.activePage = 'console';
                  if (this.onSelectPage) {
                    this.onSelectPage('console');
                  }
                }
              })

              SideDrawerNavRow({
                symbolIcon: $r('sys.symbol.compass_circle'),
                label: '浏览器',
                isSelected: this.activePage === 'browser',
                onClickItem: () => {
                  this.activePage = 'browser';
                  if (this.onSelectPage) {
                    this.onSelectPage('browser');
                  }
                }
              })
            }
            .width('100%')
            .padding(6)
            .backgroundColor($r('sys.color.comp_background_list_card'))
            .borderRadius(20)
          }

          // Section Title: System & Runtime
          ListItem() {
            Text('运行与调试')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_secondary'))
              .padding({ left: 12, top: 4 })
          }

          // Group 2: Unified System Settings Card (Debug + Keep-Alive + Thinking Capsule)
          ListItem() {
            Column() {
              // Row 1: Developer Debugging
              Row({ space: 12 }) {
                SymbolGlyph($r('sys.symbol.wrench_and_screwdriver'))
                  .fontSize(20)
                  .fontColor([$r('sys.color.icon_emphasize')])
                  .renderingStrategy(SymbolRenderingStrategy.MULTIPLE_OPACITY)

                Column({ space: 2 }) {
                  Text('开发者调试')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('sys.color.font_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })

                  Text(this.getDebugSummary().subtitle)
                    .fontSize(12)
                    .fontColor($r('sys.color.font_secondary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Row({ space: 5 }) {
                  Circle({ width: 6, height: 6 })
                    .fill(this.getStatusDotColor())
                  Text(this.getDebugSummary().badgeText)
                    .fontSize(12)
                    .fontColor(this.getStatusTextColor())
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(18)
                    .fontColor([$r('sys.color.icon_tertiary')])
                }
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .constraintSize({ minHeight: 56 })
              .padding({ left: 14, right: 12, top: 10, bottom: 10 })
              .alignItems(VerticalAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                if (this.onOpenDebugGuide) {
                  this.onOpenDebugGuide();
                }
              })

              Divider()
                .color($r('sys.color.comp_divider'))
                .strokeWidth(0.5)
                .margin({ left: 46, right: 14 })

              // Row 2: Background Keep-Alive (ClashBox MENU pattern)
              Row({ space: 12 }) {
                SymbolGlyph($r('sys.symbol.bolt_filled_on_circle'))
                  .fontSize(20)
                  .fontColor([$r('sys.color.icon_emphasize')])
                  .renderingStrategy(SymbolRenderingStrategy.MULTIPLE_OPACITY)

                Column({ space: 2 }) {
                  Text('后台保活')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('sys.color.font_primary'))
                    .maxLines(1)

                  Text(this.bgKeepAliveStatusText)
                    .fontSize(12)
                    .fontColor($r('sys.color.font_secondary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Row({ space: 5 }) {
                  Text(this.getKeepAliveModeLabel(this.bgKeepAliveMode))
                    .fontSize(13)
                    .fontColor($r('sys.color.font_secondary'))
                  SymbolGlyph($r('sys.symbol.arrowtriangle_down_fill'))
                    .fontSize(11)
                    .fontColor([$r('sys.color.icon_tertiary')])
                }
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .constraintSize({ minHeight: 56 })
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .alignItems(VerticalAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .bindMenu(this.showKeepAliveMenu, this.KeepAliveModeMenu(), {
                placement: Placement.BottomRight,
                onDisappear: () => {
                  this.showKeepAliveMenu = false;
                }
              })
              .onClick(() => {
                this.showKeepAliveMenu = true;
              })

              Divider()
                .color($r('sys.color.comp_divider'))
                .strokeWidth(0.5)
                .margin({ left: 46, right: 14 })

              // Row 3: Thinking Capsule (ClashBox toggleRowList pattern)
              Row({ space: 12 }) {
                SymbolGlyph($r('sys.symbol.circle_filled_and_circle'))
                  .fontSize(20)
                  .fontColor([$r('sys.color.icon_emphasize')])
                  .renderingStrategy(SymbolRenderingStrategy.MULTIPLE_OPACITY)

                Column({ space: 2 }) {
                  Text('思考胶囊')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('sys.color.font_primary'))
                    .maxLines(1)

                  Text(this.thinkingCapsuleSurface)
                    .fontSize(12)
                    .fontColor($r('sys.color.font_secondary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Toggle({ type: ToggleType.Switch, isOn: this.thinkingCapsuleEnabled })
                  .selectedColor($r('sys.color.icon_emphasize'))
                  .hitTestBehavior(HitTestMode.None)
              }
              .width('100%')
              .constraintSize({ minHeight: 56 })
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .alignItems(VerticalAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .onClick(() => {
                ThinkingCapsuleManager.getInstance().setEnabled(!this.thinkingCapsuleEnabled);
              })

              Divider()
                .color($r('sys.color.comp_divider'))
                .strokeWidth(0.5)
                .margin({ left: 46, right: 14 })

              // Row 4: Local Linux / Remote SSH (HiSH)
              Row({ space: 12 }) {
                SymbolGlyph($r('sys.symbol.doc_plaintext'))
                  .fontSize(20)
                  .fontColor([$r('sys.color.icon_emphasize')])
                  .renderingStrategy(SymbolRenderingStrategy.MULTIPLE_OPACITY)

                Column({ space: 2 }) {
                  Text('本地 Linux / SSH')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('sys.color.font_primary'))
                    .maxLines(1)

                  Text(this.remoteEnabled && this.remoteHost ? `${this.remoteHost}:${this.remotePort}` : '未启用 · 可连接 HiSH')
                    .fontSize(12)
                    .fontColor($r('sys.color.font_secondary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Row({ space: 5 }) {
                  Circle({ width: 6, height: 6 })
                    .fill(this.remoteEnabled ? $r('sys.color.confirm') : $r('sys.color.icon_tertiary'))
                  Text(this.remoteEnabled ? '已启用' : '未启用')
                    .fontSize(12)
                    .fontColor(this.remoteEnabled ? $r('sys.color.font_secondary') : $r('sys.color.font_tertiary'))
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(18)
                    .fontColor([$r('sys.color.icon_tertiary')])
                }
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .constraintSize({ minHeight: 56 })
              .padding({ left: 14, right: 12, top: 10, bottom: 10 })
              .alignItems(VerticalAlign.Center)
              .clickEffect({ level: ClickEffectLevel.LIGHT })
              .bindSheet($$this.showRemoteSshSheet, this.RemoteSshSheet(), {
                detents: [SheetSize.MEDIUM],
                dragBar: true,
                showClose: true
              })
              .onClick(() => {
                this.loadRemoteSshState();
                this.remoteTestResult = '';
                this.showRemoteSshSheet = true;
              })
            }
            .width('100%')
            .backgroundColor($r('sys.color.comp_background_list_card'))
            .borderRadius(20)
          }
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 14, right: 14 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)

        // Lightweight Native Footer (Mika-inspired "关于 Swai •" non-intrusive update badge)
        Row() {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.info_circle'))
              .fontSize(16)
              .fontColor([$r('sys.color.icon_secondary')])
            Text('关于 Swai')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_secondary'))

            if (this.appUpdateShowBadge) {
              Circle({ width: 7, height: 7 })
                .fill($r('sys.color.alert'))
            }
          }
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(12)
          .alignItems(VerticalAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT })
          .onClick(() => {
            if (this.onOpenAbout) {
              this.onOpenAbout();
            }
          })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: 28 })
        .alignItems(VerticalAlign.Center)
      }
      .width('78%')
      .constraintSize({ maxWidth: 320 })
      .height('100%')
      .backgroundColor($r('sys.color.background_secondary'))
      .borderRadius({ topRight: 24, bottomRight: 24 })
      .shadow({ radius: 28, color: 'rgba(0, 0, 0, 0.14)', offsetX: 4, offsetY: 0 })
      .offset({ x: this.isOpen ? 0 : -360 })
      .animation({ duration: 260, curve: Curve.FastOutSlowIn })
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(this.isOpen ? HitTestMode.Default : HitTestMode.None)
  }
}
