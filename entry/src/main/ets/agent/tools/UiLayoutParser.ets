/*
 * Pure ArkTS parser, filter, and formatter for HarmonyOS `uitest dumpLayout` JSON trees.
 * Kept isolated from native OS imports so layout parsing and matching can be unit-tested cleanly.
 */

export interface UiBounds {
  left: number;
  top: number;
  right: number;
  bottom: number;
  width: number;
  height: number;
  cx: number;
  cy: number;
  raw: string;
}

export interface UiWindowInfo {
  hostWindowId: string;
  bundleName: string;
  abilityName: string;
  pagePath: string;
  focused: boolean;
  bounds: UiBounds;
  nodeCount: number;
  interactiveCount: number;
}

export interface UiNode {
  index: number;
  text: string;
  hint: string;
  description: string;
  id: string;
  type: string;
  bundleName: string;
  abilityName: string;
  pagePath: string;
  hostWindowId: string;
  bounds: UiBounds;
  clickable: boolean;
  scrollable: boolean;
  enabled: boolean;
  visible: boolean;
  focused: boolean;
  selected: boolean;
  checked: boolean;
  longClickable: boolean;
  depth: number;
}

export interface UiNodeQuery {
  ref?: string | number;
  text?: string;
  containsText?: string;
  id?: string;
  nodeType?: string;
  clickableOnly?: boolean;
  scrollableOnly?: boolean;
}

export interface UiTreeParseResult {
  nodes: UiNode[];
  windows: UiWindowInfo[];
  activeBundle: string;
  activePagePath: string;
  activeWindowBounds?: UiBounds;
  overlayExcludeBounds?: UiBounds[];
  treeQuality: 'full' | 'sparse' | 'empty';
  totalVisited: number;
  screenWidth: number;
  screenHeight: number;
}

const SYSTEM_DIALOG_RE: RegExp = /选择打开方式|允许|禁止|始终允许|仅使用期间允许|取消|确定|权限|授予|不再询问/;
const SELF_CAPSULE_RE: RegExp = /后台保活运行中|点击返回\s*Swai|Swai\s*思考胶囊|正在分析界面并规划下一步|正在理解任务需求/;

interface OverlayStripResult {
  nodes: UiNode[];
  windows: UiWindowInfo[];
  excludeBounds: UiBounds[];
}

export class UiLayoutParser {
  static parseBounds(boundsText: string): UiBounds | null {
    if (!boundsText || typeof boundsText !== 'string') {
      return null;
    }
    const m = boundsText.match(/\[\s*(-?\d+)\s*,\s*(-?\d+)\s*\]\s*\[\s*(-?\d+)\s*,\s*(-?\d+)\s*\]/);
    if (!m) {
      return null;
    }
    const left = parseInt(m[1], 10);
    const top = parseInt(m[2], 10);
    const right = parseInt(m[3], 10);
    const bottom = parseInt(m[4], 10);
    const width = right - left;
    const height = bottom - top;
    if (!Number.isFinite(left) || !Number.isFinite(top) || width <= 0 || height <= 0) {
      return null;
    }
    return {
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      width: width,
      height: height,
      cx: Math.round((left + right) / 2),
      cy: Math.round((top + bottom) / 2),
      raw: `[${left},${top}][${right},${bottom}]`
    };
  }

  private static readBool(attrs: Record<string, Object>, key: string, defaultVal: boolean): boolean {
    const val = attrs[key];
    if (typeof val === 'boolean') {
      return val;
    }
    if (typeof val === 'string') {
      const lower = val.trim().toLowerCase();
      if (lower === 'true' || lower === '1') return true;
      if (lower === 'false' || lower === '0') return false;
    }
    return defaultVal;
  }

  private static readStr(attrs: Record<string, Object>, key: string): string {
    const val = attrs[key];
    return typeof val === 'string' ? val : '';
  }

  private static computeTreeQuality(nodes: UiNode[]): 'full' | 'sparse' | 'empty' {
    if (nodes.length === 0) return 'empty';
    let labeledOrInteractive = 0;
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      if (n.text.length > 0 || n.hint.length > 0 || n.description.length > 0 || n.clickable || n.scrollable) {
        labeledOrInteractive++;
      }
    }
    if (labeledOrInteractive === 0) return 'empty';
    return labeledOrInteractive < 3 ? 'sparse' : 'full';
  }

  private static computeBoundingBox(nodes: UiNode[]): UiBounds | undefined {
    if (nodes.length === 0) return undefined;
    let left = nodes[0].bounds.left;
    let top = nodes[0].bounds.top;
    let right = nodes[0].bounds.right;
    let bottom = nodes[0].bounds.bottom;
    for (let i = 1; i < nodes.length; i++) {
      const b = nodes[i].bounds;
      if (b.left < left) left = b.left;
      if (b.top < top) top = b.top;
      if (b.right > right) right = b.right;
      if (b.bottom > bottom) bottom = b.bottom;
    }
    const width = right - left;
    const height = bottom - top;
    if (width <= 0 || height <= 0) return undefined;
    return {
      left: left, top: top, right: right, bottom: bottom,
      width: width, height: height,
      cx: Math.round((left + right) / 2),
      cy: Math.round((top + bottom) / 2),
      raw: `[${left},${top}][${right},${bottom}]`
    };
  }

  static extractTree(rawJson: string, includeUninteractive: boolean = false): UiTreeParseResult {
    const trimmed = (rawJson ?? '').trim();
    if (trimmed.length === 0) {
      throw new Error('Layout JSON output is empty');
    }
    const parsed = JSON.parse(trimmed) as Object;
    const nodes: UiNode[] = [];
    const windowMap: Map<string, UiWindowInfo> = new Map();
    let totalVisited = 0;
    let screenWidth = 0;
    let screenHeight = 0;

    const visit = (
      item: Object,
      depth: number,
      inheritedBundle: string,
      inheritedAbility: string,
      inheritedPagePath: string,
      inheritedWinId: string,
      inheritedFocused: boolean
    ): string[] => {
      if (!item || typeof item !== 'object') {
        return [];
      }
      totalVisited++;
      const obj = item as Record<string, Object>;
      const rawAttrs = obj['attributes'];
      const attrs: Record<string, Object> =
        (rawAttrs && typeof rawAttrs === 'object' && !Array.isArray(rawAttrs))
          ? (rawAttrs as Record<string, Object>)
          : obj;

      const rawBundle = (UiLayoutParser.readStr(attrs, 'bundleName') || UiLayoutParser.readStr(obj, 'bundleName')).trim();
      const rawAbility = (UiLayoutParser.readStr(attrs, 'abilityName') || UiLayoutParser.readStr(obj, 'abilityName')).trim();
      const rawPagePath = (UiLayoutParser.readStr(attrs, 'pagePath') || UiLayoutParser.readStr(obj, 'pagePath')).trim();
      const rawWinId = (UiLayoutParser.readStr(attrs, 'hostWindowId') || UiLayoutParser.readStr(obj, 'hostWindowId')).trim();

      const bundleChanged = rawBundle.length > 0 && rawBundle !== inheritedBundle;
      const currentBundle = rawBundle.length > 0 ? rawBundle : inheritedBundle;
      const currentAbility = rawAbility.length > 0 ? rawAbility : (bundleChanged ? '' : inheritedAbility);
      const currentPagePath = rawPagePath.length > 0 ? rawPagePath : (bundleChanged ? '' : inheritedPagePath);
      const currentWinId = rawWinId.length > 0 ? rawWinId : inheritedWinId;

      const focused = UiLayoutParser.readBool(attrs, 'focused', false);
      const windowFocused = focused || inheritedFocused;
      const bounds = UiLayoutParser.parseBounds(UiLayoutParser.readStr(attrs, 'bounds') || UiLayoutParser.readStr(obj, 'bounds'));

      let pushedNode: UiNode | null = null;
      const ownLabels: string[] = [];

      if (bounds !== null) {
        if (bounds.right > screenWidth) screenWidth = bounds.right;
        if (bounds.bottom > screenHeight) screenHeight = bounds.bottom;
        const visible = UiLayoutParser.readBool(attrs, 'visible', true);
        const enabled = UiLayoutParser.readBool(attrs, 'enabled', true);
        const clickable = UiLayoutParser.readBool(attrs, 'clickable', false);
        const scrollable = UiLayoutParser.readBool(attrs, 'scrollable', false);
        const selected = UiLayoutParser.readBool(attrs, 'selected', false);
        const checked = UiLayoutParser.readBool(attrs, 'checked', false);
        const longClickable = UiLayoutParser.readBool(attrs, 'longClickable', false);
        const text = UiLayoutParser.readStr(attrs, 'text').trim();
        const hint = UiLayoutParser.readStr(attrs, 'hint').trim();
        const description = (UiLayoutParser.readStr(attrs, 'description') ||
          UiLayoutParser.readStr(attrs, 'accessibilityText')).trim();
        const id = UiLayoutParser.readStr(attrs, 'id').trim();
        const nodeType = (UiLayoutParser.readStr(attrs, 'type') || 'Component').trim();

        if (currentBundle.length > 0 && visible) {
          const winKey = `${currentWinId}|${currentBundle}`;
          let winInfo = windowMap.get(winKey);
          if (!winInfo) {
            winInfo = {
              hostWindowId: currentWinId,
              bundleName: currentBundle,
              abilityName: currentAbility,
              pagePath: currentPagePath,
              focused: windowFocused,
              bounds: bounds,
              nodeCount: 0,
              interactiveCount: 0
            };
            windowMap.set(winKey, winInfo);
          } else {
            if (winInfo.abilityName.length === 0 && currentAbility.length > 0) winInfo.abilityName = currentAbility;
            if (winInfo.pagePath.length === 0 && currentPagePath.length > 0) winInfo.pagePath = currentPagePath;
            if (focused) winInfo.focused = true;
            if (bounds.width * bounds.height > winInfo.bounds.width * winInfo.bounds.height) winInfo.bounds = bounds;
          }
          winInfo.nodeCount++;
          if (clickable || scrollable || text.length > 0 || description.length > 0) {
            winInfo.interactiveCount++;
          }
        }

        const primaryLabel = text.length > 0 ? text : (description.length > 0 ? description : hint);
        if (primaryLabel.length > 0) ownLabels.push(primaryLabel);

        const hasMeaningfulLabel = text.length > 0 || hint.length > 0 || description.length > 0 || id.length > 0;
        if (visible && (includeUninteractive || clickable || scrollable || hasMeaningfulLabel)) {
          pushedNode = {
            index: nodes.length,
            text: text,
            hint: hint,
            description: description,
            id: id,
            type: nodeType,
            bundleName: currentBundle,
            abilityName: currentAbility,
            pagePath: currentPagePath,
            hostWindowId: currentWinId,
            bounds: bounds,
            clickable: clickable,
            scrollable: scrollable,
            enabled: enabled,
            visible: visible,
            focused: focused,
            selected: selected,
            checked: checked,
            longClickable: longClickable,
            depth: depth
          };
          nodes.push(pushedNode);
        }
      }

      const descendantLabels: string[] = [];
      const rawChildren = obj['children'];
      if (Array.isArray(rawChildren)) {
        for (let i = 0; i < rawChildren.length; i++) {
          const childLabels = visit(
            rawChildren[i] as Object, depth + 1,
            currentBundle, currentAbility, currentPagePath, currentWinId, windowFocused
          );
          for (let j = 0; j < childLabels.length && descendantLabels.length < 6; j++) {
            const lbl = childLabels[j];
            if (lbl.length > 0 && !descendantLabels.includes(lbl)) {
              descendantLabels.push(lbl);
            }
          }
        }
      }

      if (pushedNode !== null && pushedNode.clickable &&
        pushedNode.text.length === 0 && pushedNode.description.length === 0 && pushedNode.hint.length === 0 &&
        descendantLabels.length > 0) {
        const joined = descendantLabels.slice(0, 3).join(' | ');
        pushedNode.description = joined.length > 60 ? joined.substring(0, 57) + '...' : joined;
      }

      return ownLabels.length > 0 ? ownLabels : descendantLabels;
    };

    if (Array.isArray(parsed)) {
      const list = parsed as Object[];
      for (let i = 0; i < list.length; i++) {
        visit(list[i], 0, '', '', '', '', false);
      }
    } else {
      visit(parsed, 0, '', '', '', '', false);
    }

    const baseResult: UiTreeParseResult = {
      nodes: nodes,
      windows: Array.from(windowMap.values()),
      activeBundle: '',
      activePagePath: '',
      activeWindowBounds: undefined,
      treeQuality: UiLayoutParser.computeTreeQuality(nodes),
      totalVisited: totalVisited,
      screenWidth: screenWidth > 0 ? screenWidth : 1080,
      screenHeight: screenHeight > 0 ? screenHeight : 2400
    };
    return UiLayoutParser.populateActiveWindowMeta(baseResult);
  }

  private static isStatusBarWindow(w: UiWindowInfo): boolean {
    return w.bundleName === 'com.ohos.sceneboard' && (w.bounds.height <= 200 || w.bounds.bottom <= 220);
  }

  private static isSelfOverlayWindow(
    w: UiWindowInfo,
    allNodes: UiNode[],
    allWindows: UiWindowInfo[],
    screenW: number,
    screenH: number,
    capsuleVisible: boolean,
    pipWindowId: string,
    requestedBundle: string
  ): boolean {
    if (requestedBundle === 'com.shuwei.shellbridge') {
      return false;
    }
    if (pipWindowId.length > 0 && w.hostWindowId === pipWindowId) {
      return true;
    }
    if (w.bundleName === 'com.shuwei.shellbridge') {
      const isCompact = w.bounds.width <= screenW * 0.62 && w.bounds.height <= screenH * 0.38;
      if (isCompact || capsuleVisible) {
        return true;
      }
      const hasOtherApp = allWindows.some((other: UiWindowInfo) =>
        other.bundleName !== 'com.shuwei.shellbridge' && other.bundleName !== 'com.ohos.sceneboard'
      );
      return hasOtherApp;
    }
    if (w.bundleName === 'com.ohos.sceneboard' && !UiLayoutParser.isStatusBarWindow(w)) {
      const hasDialogText = allNodes.some((n: UiNode) =>
        n.bundleName === 'com.ohos.sceneboard' &&
        (w.hostWindowId.length === 0 || n.hostWindowId === w.hostWindowId) &&
        SYSTEM_DIALOG_RE.test(`${n.text} ${n.description}`)
      );
      if (hasDialogText) {
        return false;
      }
      const hasCapsuleText = allNodes.some((n: UiNode) =>
        n.bundleName === 'com.ohos.sceneboard' &&
        (w.hostWindowId.length === 0 || n.hostWindowId === w.hostWindowId) &&
        SELF_CAPSULE_RE.test(`${n.text} ${n.description}`)
      );
      if (hasCapsuleText) {
        return true;
      }
      if (capsuleVisible) {
        const isCompactPip = w.bounds.width >= 120 && w.bounds.height >= 80 &&
          w.bounds.width <= screenW * 0.58 && w.bounds.height <= screenH * 0.30;
        if (isCompactPip) {
          return true;
        }
      }
    }
    return false;
  }

  /**
   * Strips Swai host / PiP Thinking Capsule windows from nodes and window listings while
   * preserving their exact screen bounds for OCR masking and click-collision avoidance.
   */
  private static stripSelfOverlay(
    tree: UiTreeParseResult,
    requestedBundle: string,
    capsuleVisible: boolean,
    pipWindowId: string
  ): OverlayStripResult {
    const excludeBounds: UiBounds[] = [];
    const excludedWinKeys: Set<string> = new Set();
    const excludedWinIds: Set<string> = new Set();
    if (pipWindowId.length > 0 && requestedBundle !== 'com.shuwei.shellbridge') {
      excludedWinIds.add(pipWindowId);
    }

    const cleanWindows: UiWindowInfo[] = [];
    for (let i = 0; i < tree.windows.length; i++) {
      const w = tree.windows[i];
      if (w.bounds.width > 0 && w.bounds.height > 0 &&
        UiLayoutParser.isSelfOverlayWindow(
          w, tree.nodes, tree.windows, tree.screenWidth, tree.screenHeight,
          capsuleVisible, pipWindowId, requestedBundle
        )) {
        excludeBounds.push(w.bounds);
        excludedWinKeys.add(`${w.hostWindowId}|${w.bundleName}`);
        if (w.hostWindowId.length > 0) {
          excludedWinIds.add(w.hostWindowId);
        }
      } else {
        cleanWindows.push(w);
      }
    }

    if (excludedWinKeys.size === 0 && excludedWinIds.size === 0 && requestedBundle === 'com.shuwei.shellbridge') {
      return { nodes: tree.nodes, windows: cleanWindows, excludeBounds: excludeBounds };
    }

    const cleanNodes: UiNode[] = [];
    for (let i = 0; i < tree.nodes.length; i++) {
      const n = tree.nodes[i];
      if (n.hostWindowId.length > 0 && excludedWinIds.has(n.hostWindowId)) {
        continue;
      }
      if (excludedWinKeys.has(`${n.hostWindowId}|${n.bundleName}`)) {
        continue;
      }
      if (requestedBundle !== 'com.shuwei.shellbridge' &&
        (n.bundleName === 'com.shuwei.shellbridge' || n.bundleName === 'com.ohos.sceneboard') &&
        SELF_CAPSULE_RE.test(`${n.text} ${n.description}`)) {
        continue;
      }
      cleanNodes.push(n);
    }

    return { nodes: cleanNodes, windows: cleanWindows, excludeBounds: excludeBounds };
  }

  /**
   * Computes overlay regions (Swai host / PiP Thinking Capsule) to exclude from OCR.
   * Carefully avoids excluding real system dialogs (permission prompts, clone chooser "选择打开方式")
   * that are also hosted under com.ohos.sceneboard.
   */
  private static extractOverlayExcludeBounds(
    windows: UiWindowInfo[],
    allNodes: UiNode[],
    activeBundle: string,
    screenW: number,
    screenH: number,
    capsuleVisible: boolean = false,
    pipWindowId: string = ''
  ): UiBounds[] {
    if (activeBundle === 'com.shuwei.shellbridge' || activeBundle.length === 0) {
      return [];
    }
    const excludes: UiBounds[] = [];
    for (let i = 0; i < windows.length; i++) {
      const w = windows[i];
      if (w.bounds.width <= 0 || w.bounds.height <= 0) {
        continue;
      }
      if (UiLayoutParser.isSelfOverlayWindow(
        w, allNodes, windows, screenW, screenH, capsuleVisible, pipWindowId, activeBundle
      )) {
        excludes.push(w.bounds);
      }
    }
    return excludes;
  }

  static isSplitScreenLayout(tree?: UiTreeParseResult | null): boolean {
    if (!tree || !tree.activeWindowBounds || !tree.windows || tree.windows.length < 2) {
      return false;
    }
    const active = tree.activeBundle || '';
    for (let i = 0; i < tree.windows.length; i++) {
      const w = tree.windows[i];
      if (w.bundleName === active || w.bundleName === 'com.ohos.sceneboard') {
        continue;
      }
      if (w.bounds.width >= tree.screenWidth * 0.4 && w.bounds.height >= tree.screenHeight * 0.3) {
        return true;
      }
    }
    return false;
  }

  private static populateActiveWindowMeta(tree: UiTreeParseResult, capsuleVisible: boolean = false): UiTreeParseResult {
    let activeBundle = '';
    let activePagePath = '';
    let activeWindowBounds: UiBounds | undefined = undefined;

    for (let i = 0; i < tree.windows.length; i++) {
      const w = tree.windows[i];
      if (w.bundleName !== 'com.shuwei.shellbridge' && w.bundleName !== 'com.ohos.sceneboard') {
        if (!activeWindowBounds || w.focused || w.interactiveCount > 0) {
          activeBundle = w.bundleName;
          activePagePath = w.pagePath;
          activeWindowBounds = w.bounds;
          if (w.focused) break;
        }
      }
    }

    if (activeBundle.length === 0 && tree.nodes.length > 0) {
      for (let i = 0; i < tree.nodes.length; i++) {
        if (tree.nodes[i].bundleName.length > 0) {
          activeBundle = tree.nodes[i].bundleName;
          activePagePath = tree.nodes[i].pagePath;
          break;
        }
      }
      activeWindowBounds = UiLayoutParser.computeBoundingBox(tree.nodes);
    }

    return {
      nodes: tree.nodes,
      windows: tree.windows,
      activeBundle: activeBundle,
      activePagePath: activePagePath,
      activeWindowBounds: activeWindowBounds,
      overlayExcludeBounds: UiLayoutParser.extractOverlayExcludeBounds(
        tree.windows, tree.nodes, activeBundle, tree.screenWidth, tree.screenHeight, capsuleVisible
      ),
      treeQuality: UiLayoutParser.computeTreeQuality(tree.nodes),
      totalVisited: tree.totalVisited,
      screenWidth: tree.screenWidth,
      screenHeight: tree.screenHeight
    };
  }

  private static selectSceneboardSheetWindow(windows: UiWindowInfo[]): UiWindowInfo | undefined {
    const sheets = windows.filter((w: UiWindowInfo) =>
      w.bundleName === 'com.ohos.sceneboard' && !UiLayoutParser.isStatusBarWindow(w)
    );
    if (sheets.length === 0) return undefined;
    sheets.sort((a: UiWindowInfo, b: UiWindowInfo) => {
      if (a.focused !== b.focused) return a.focused ? -1 : 1;
      if (a.bounds.height !== b.bounds.height) return b.bounds.height - a.bounds.height;
      return b.interactiveCount - a.interactiveCount;
    });
    return sheets[0];
  }

  static filterToTargetWindow(
    tree: UiTreeParseResult,
    bundleName?: string,
    capsuleVisible: boolean = false,
    pipWindowId: string = ''
  ): UiTreeParseResult {
    const requested = (bundleName ?? '').trim();
    const stripped = UiLayoutParser.stripSelfOverlay(tree, requested, capsuleVisible, pipWindowId);
    const cleanNodes = stripped.nodes;
    const cleanWindows = stripped.windows;
    const excludeBounds = stripped.excludeBounds;

    if (requested.length > 0) {
      if (requested === 'com.ohos.sceneboard' || requested.toLowerCase().includes('sceneboard')) {
        const sheetWin = UiLayoutParser.selectSceneboardSheetWindow(cleanWindows);
        if (sheetWin) {
          const sheetNodes = cleanNodes.filter((n: UiNode) =>
            n.bundleName === sheetWin.bundleName &&
            (sheetWin.hostWindowId.length === 0 || n.hostWindowId === sheetWin.hostWindowId)
          );
          if (sheetNodes.length > 0) {
            return {
              nodes: sheetNodes,
              windows: cleanWindows,
              activeBundle: sheetWin.bundleName,
              activePagePath: sheetWin.pagePath,
              activeWindowBounds: sheetWin.bounds,
              overlayExcludeBounds: excludeBounds,
              treeQuality: UiLayoutParser.computeTreeQuality(sheetNodes),
              totalVisited: tree.totalVisited,
              screenWidth: tree.screenWidth,
              screenHeight: tree.screenHeight
            };
          }
        }
      } else {
        const filtered = cleanNodes.filter((n: UiNode) =>
          n.bundleName === requested || n.bundleName.includes(requested)
        );
        if (filtered.length > 0) {
          let matchedPage = '';
          for (let i = 0; i < filtered.length; i++) {
            if (filtered[i].pagePath.length > 0) {
              matchedPage = filtered[i].pagePath;
              break;
            }
          }
          const winMatch = cleanWindows.find((w: UiWindowInfo) =>
            w.bundleName === requested || w.bundleName.includes(requested)
          );
          return {
            nodes: filtered,
            windows: cleanWindows,
            activeBundle: filtered[0].bundleName,
            activePagePath: matchedPage.length > 0 ? matchedPage : (winMatch ? winMatch.pagePath : ''),
            activeWindowBounds: winMatch ? winMatch.bounds : UiLayoutParser.computeBoundingBox(filtered),
            overlayExcludeBounds: excludeBounds,
            treeQuality: UiLayoutParser.computeTreeQuality(filtered),
            totalVisited: tree.totalVisited,
            screenWidth: tree.screenWidth,
            screenHeight: tree.screenHeight
          };
        }
      }
    }

    const nonSystem = cleanWindows.filter((w: UiWindowInfo) =>
      w.bundleName !== 'com.shuwei.shellbridge' && w.bundleName !== 'com.ohos.sceneboard'
    );
    let targetWin: UiWindowInfo | undefined = undefined;
    if (nonSystem.length > 0) {
      targetWin = nonSystem.find((w: UiWindowInfo) => w.focused) ||
        nonSystem.slice().sort((a: UiWindowInfo, b: UiWindowInfo) => b.interactiveCount - a.interactiveCount)[0];
    } else if (cleanWindows.length > 0) {
      targetWin = UiLayoutParser.selectSceneboardSheetWindow(cleanWindows);
    }

    if (targetWin) {
      const winNodes = cleanNodes.filter((n: UiNode) =>
        n.bundleName === targetWin!.bundleName &&
        (targetWin!.bundleName !== 'com.ohos.sceneboard' ||
          targetWin!.hostWindowId.length === 0 ||
          n.hostWindowId === targetWin!.hostWindowId)
      );
      if (winNodes.length > 0) {
        return {
          nodes: winNodes,
          windows: cleanWindows,
          activeBundle: targetWin.bundleName,
          activePagePath: targetWin.pagePath,
          activeWindowBounds: targetWin.bounds,
          overlayExcludeBounds: excludeBounds,
          treeQuality: UiLayoutParser.computeTreeQuality(winNodes),
          totalVisited: tree.totalVisited,
          screenWidth: tree.screenWidth,
          screenHeight: tree.screenHeight
        };
      }
    }

    const fallbackTree: UiTreeParseResult = {
      nodes: cleanNodes,
      windows: cleanWindows,
      activeBundle: '',
      activePagePath: '',
      activeWindowBounds: undefined,
      overlayExcludeBounds: excludeBounds,
      treeQuality: UiLayoutParser.computeTreeQuality(cleanNodes),
      totalVisited: tree.totalVisited,
      screenWidth: tree.screenWidth,
      screenHeight: tree.screenHeight
    };
    const populated = UiLayoutParser.populateActiveWindowMeta(fallbackTree, capsuleVisible);
    populated.overlayExcludeBounds = excludeBounds;
    return populated;
  }

  private static labelMatchesExact(node: UiNode, targetLower: string): boolean {
    return node.text.toLowerCase() === targetLower ||
      node.hint.toLowerCase() === targetLower ||
      node.description.toLowerCase() === targetLower;
  }

  private static labelContains(node: UiNode, needleLower: string): boolean {
    return node.text.toLowerCase().includes(needleLower) ||
      node.hint.toLowerCase().includes(needleLower) ||
      node.description.toLowerCase().includes(needleLower);
  }

  static filterNodes(nodes: UiNode[], query: UiNodeQuery): UiNode[] {
    if (query.ref !== undefined && query.ref !== null) {
      const refIndex = parseInt(String(query.ref).trim().replace(/^@/, ''), 10);
      if (Number.isFinite(refIndex)) {
        const direct = nodes.filter((n: UiNode) => n.index === refIndex);
        if (direct.length > 0) return direct;
      }
    }

    const exactText = (query.text ?? '').trim().toLowerCase();
    const containsText = (query.containsText ?? '').trim().toLowerCase();
    const targetId = (query.id ?? '').trim().toLowerCase();
    const targetType = (query.nodeType ?? '').trim().toLowerCase();

    const candidates = nodes.filter((node: UiNode) => {
      if (query.clickableOnly === true && !node.clickable) return false;
      if (query.scrollableOnly === true && !node.scrollable) return false;
      if (targetId.length > 0 && !node.id.toLowerCase().includes(targetId)) return false;
      if (targetType.length > 0 && !node.type.toLowerCase().includes(targetType)) return false;
      if (exactText.length > 0 && !UiLayoutParser.labelContains(node, exactText)) return false;
      if (containsText.length > 0 &&
        !UiLayoutParser.labelContains(node, containsText) &&
        !node.id.toLowerCase().includes(containsText)) {
        return false;
      }
      return true;
    });

    candidates.sort((a: UiNode, b: UiNode) => {
      const scoreNode = (n: UiNode): number => {
        let score = 0;
        if (exactText.length > 0 && UiLayoutParser.labelMatchesExact(n, exactText)) score += 100;
        if (targetId.length > 0 && n.id.toLowerCase() === targetId) score += 80;
        if (n.enabled) score += 20;
        if (n.clickable) score += 15;
        return score;
      };
      const diff = scoreNode(b) - scoreNode(a);
      return diff !== 0 ? diff : (a.index - b.index);
    });
    return candidates;
  }

  static formatNodeLine(node: UiNode): string {
    const parts: string[] = [`@${node.index}`, `[${node.type}]`];
    if (node.text.length > 0) parts.push(`text="${node.text}"`);
    if (node.hint.length > 0) parts.push(`hint="${node.hint}"`);
    if (node.description.length > 0) parts.push(`desc="${node.description}"`);
    if (node.id.length > 0) parts.push(`id="${node.id}"`);
    parts.push(`center=(${node.bounds.cx},${node.bounds.cy})`);
    parts.push(`bounds=${node.bounds.raw}`);
    const flags: string[] = [];
    if (node.clickable) flags.push('clickable');
    if (node.longClickable) flags.push('longClickable');
    if (node.scrollable) flags.push('scrollable');
    if (node.focused) flags.push('focused');
    if (node.selected) flags.push('selected');
    if (node.checked) flags.push('checked');
    if (!node.enabled) flags.push('disabled');
    if (flags.length > 0) parts.push(flags.join(','));
    return parts.join(' ');
  }

  static formatSummary(tree: UiTreeParseResult, filtered: UiNode[], maxItems: number = 100): string {
    const appLabel = tree.activeBundle || 'unknown';
    const pageLabel = tree.activePagePath || 'unknown';
    const lines: string[] = [
      `Screen: ${tree.screenWidth}x${tree.screenHeight} | App: ${appLabel} | Page: ${pageLabel} | TreeQuality: ${tree.treeQuality} | Matched: ${filtered.length}/${tree.totalVisited}`
    ];
    if (tree.windows && tree.windows.length > 1) {
      const winParts: string[] = [];
      for (let i = 0; i < tree.windows.length; i++) {
        const w = tree.windows[i];
        winParts.push(`${w.bundleName}${w.pagePath ? `(${w.pagePath})` : ''} ${w.bounds.raw}`);
      }
      lines.push(`Windows: ${winParts.join(' ; ')}`);
    }
    if (filtered.length === 0) {
      lines.push('(No matching visible UI nodes found)');
      return lines.join('\n');
    }
    const cap = Math.min(filtered.length, Math.max(1, maxItems));
    for (let i = 0; i < cap; i++) {
      lines.push(UiLayoutParser.formatNodeLine(filtered[i]));
    }
    if (filtered.length > cap) {
      lines.push(`... (+${filtered.length - cap} more nodes truncated; refine with text/contains_text/id/clickable_only)`);
    }
    return lines.join('\n');
  }
}
