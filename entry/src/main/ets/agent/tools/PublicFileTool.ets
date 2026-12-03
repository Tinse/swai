/*
 * Native HarmonyOS Public File Manager & System Gallery Tool (`files`).
 * Bridges Swai Agent to HarmonyOS NEXT System File Manager and System Gallery
 * using official, ACL-free Stage Model APIs:
 * - System File Manager (Download/<bundleName>/): DocumentViewPicker(DocumentPickerMode.DOWNLOAD) + fileUri + fileIo
 * - System Gallery (图库/相册): photoAccessHelper.showAssetsCreationDialog (no WRITE_IMAGEVIDEO ACL needed)
 * - Interactive Save-As & Import: DocumentViewPicker.save(DEFAULT) / select() & PhotoViewPicker.select()
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import preferences from '@ohos.data.preferences';
import buffer from '@ohos.buffer';
import hilog from '@ohos.hilog';
import { ToolDefinition, ToolFunctionDefinition, ToolParameters, ToolProperty, ToolResult } from '../types';
import { AgentWorkspace } from './AgentWorkspace';

const DOMAIN: number = 0x3F00;
const TAG: string = 'PublicFileTool';
const PREF_NAME: string = 'swai_public_files_pref';
const PREF_KEY_DIR_URI: string = 'download_dir_uri';
const PREF_KEY_DIR_PATH: string = 'download_dir_path';
const COPY_CHUNK_BYTES: number = 262144; // 256 KB
const MAX_LIST_ENTRIES: number = 200;

export interface PublicDirHandle {
  uri: string;
  path: string;
}

export interface PublicFileEntry {
  name: string;
  relativePath: string;
  isDirectory: boolean;
  size: number;
  mtime: number;
}

export interface GallerySaveItem {
  sourcePath: string;
  title: string;
  extension: string;
  isVideo: boolean;
}

export interface ImportedFileInfo {
  originalUri: string;
  workspacePath: string;
  name: string;
  size: number;
}

export interface PublicFileStat {
  size: number;
  mtime: number;
  isDirectory: boolean;
}

export interface FileNameParts {
  title: string;
  extension: string;
  fileName: string;
}

export interface PublicFileBackend {
  acquireDownloadDir(forceRefresh: boolean): Promise<PublicDirHandle>;
  pathToUri(absPath: string): string;
  exists(absPath: string): boolean;
  isDirectory(absPath: string): boolean;
  statFile(absPath: string): PublicFileStat;
  ensureDir(dirPath: string): void;
  writeText(absPath: string, content: string, append: boolean): number;
  readText(absPath: string): string;
  writeBytes(absPath: string, data: ArrayBuffer): number;
  copyPathToPath(srcPath: string, dstPath: string): number;
  copyPathToUri(srcPath: string, dstUri: string): number;
  copyUriToPath(srcUri: string, dstPath: string): number;
  listDir(dirPath: string): string[];
  deleteFile(absPath: string): void;
  deleteDirRecursive(absPath: string): void;
  saveToGallery(items: GallerySaveItem[]): Promise<string[]>;
  saveAsDialog(suggestedNames: string[], suffixes?: string[]): Promise<string[]>;
  pickDocuments(maxCount: number, suffixes?: string[]): Promise<string[]>;
  pickPhotos(maxCount: number, mediaType: 'image' | 'video' | 'all'): Promise<string[]>;
}

/**
 * Normalizes a relative subpath inside the public Download/<bundleName>/ folder.
 * Rejects path traversal ("..") and strips leading prefixes such as "download://", "public://", or "/".
 * Returns null if the subpath attempts to escape the public root.
 */
export function normalizePublicSubpath(raw: string): string | null {
  let s = (raw ?? '').trim();
  const lower = s.toLowerCase();
  const prefixes: string[] = [
    'download://',
    'public://download/',
    'public://',
    'files://',
    'download/',
    './'
  ];
  for (let i = 0; i < prefixes.length; i++) {
    if (lower.startsWith(prefixes[i])) {
      s = s.substring(prefixes[i].length);
      break;
    }
  }
  s = s.replace(/\\/g, '/').replace(/^\/+/, '').replace(/\/+$/, '');
  if (s.length === 0) {
    return '';
  }
  const segments = s.split('/');
  const clean: string[] = [];
  for (let i = 0; i < segments.length; i++) {
    const seg = segments[i].trim();
    if (seg.length === 0 || seg === '.') {
      continue;
    }
    if (seg === '..') {
      return null;
    }
    clean.push(seg);
  }
  return clean.join('/');
}

/**
 * Strips optional data URL prefix ("data:image/png;base64,") and whitespace from Base64 text.
 */
export function stripBase64DataUrl(raw: string): string {
  const trimmed = (raw ?? '').trim();
  const commaIdx = trimmed.indexOf(',');
  if (trimmed.startsWith('data:') && commaIdx > 0 && trimmed.substring(0, commaIdx).includes(';base64')) {
    return trimmed.substring(commaIdx + 1).replace(/\s+/g, '');
  }
  return trimmed.replace(/\s+/g, '');
}

/**
 * Extracts file extension (lowercase without dot) and base title from a filename or path.
 */
export function splitFileNameParts(filePath: string): FileNameParts {
  const normalized = filePath.replace(/\\/g, '/');
  const lastSlash = normalized.lastIndexOf('/');
  const fileName = lastSlash >= 0 ? normalized.substring(lastSlash + 1) : normalized;
  const lastDot = fileName.lastIndexOf('.');
  if (lastDot > 0 && lastDot < fileName.length - 1) {
    const parts: FileNameParts = {
      title: fileName.substring(0, lastDot),
      extension: fileName.substring(lastDot + 1).toLowerCase(),
      fileName: fileName
    };
    return parts;
  }
  const fallbackParts: FileNameParts = {
    title: fileName.length > 0 ? fileName : 'swai_media',
    extension: '',
    fileName: fileName
  };
  return fallbackParts;
}

function isVideoExtension(ext: string): boolean {
  const lower = ext.toLowerCase();
  return lower === 'mp4' || lower === 'mov' || lower === 'mkv' || lower === 'avi' || lower === 'webm' || lower === '3gp';
}

function sanitizeFileName(name: string, fallback: string): string {
  const cleaned = (name ?? '').replace(/[\\/:*?"<>|\r\n]+/g, '_').trim();
  return cleaned.length > 0 ? cleaned : fallback;
}

class DefaultPublicFileBackend implements PublicFileBackend {
  private cachedDir: PublicDirHandle | null = null;
  private acquirePromise: Promise<PublicDirHandle> | null = null;

  private getAbilityContext(): common.UIAbilityContext | null {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ?? null;
  }

  private async loadPersistedDir(ctx: common.UIAbilityContext): Promise<PublicDirHandle | null> {
    try {
      const pref = await preferences.getPreferences(ctx, PREF_NAME);
      const savedUri = (await pref.get(PREF_KEY_DIR_URI, '')) as string;
      const savedPath = (await pref.get(PREF_KEY_DIR_PATH, '')) as string;
      if (savedUri && savedPath && savedPath.length > 0) {
        return { uri: savedUri, path: savedPath };
      }
    } catch (_e) {
      // ignore preference load failure
    }
    return null;
  }

  private async savePersistedDir(ctx: common.UIAbilityContext, handle: PublicDirHandle): Promise<void> {
    try {
      const pref = await preferences.getPreferences(ctx, PREF_NAME);
      await pref.put(PREF_KEY_DIR_URI, handle.uri);
      await pref.put(PREF_KEY_DIR_PATH, handle.path);
      await pref.flush();
    } catch (_e) {
      // ignore preference save failure
    }
  }

  private probeWritable(dirPath: string): boolean {
    try {
      if (!fs.accessSync(dirPath)) {
        return false;
      }
      const probePath = `${dirPath}/.swai_probe_${Date.now()}`;
      const f = fs.openSync(probePath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(f.fd, 'ok');
      } finally {
        fs.closeSync(f);
      }
      try {
        fs.unlinkSync(probePath);
      } catch (_u) {}
      return true;
    } catch (_err) {
      return false;
    }
  }

  async acquireDownloadDir(forceRefresh: boolean): Promise<PublicDirHandle> {
    const ctx = this.getAbilityContext();
    if (!ctx) {
      throw new Error('UIAbilityContext is unavailable; please open Swai in the foreground first.');
    }

    if (!forceRefresh && this.cachedDir !== null && this.probeWritable(this.cachedDir.path)) {
      return this.cachedDir;
    }

    if (!forceRefresh && this.cachedDir === null) {
      const persisted = await this.loadPersistedDir(ctx);
      if (persisted !== null && this.probeWritable(persisted.path)) {
        this.cachedDir = persisted;
        return persisted;
      }
    }

    if (this.acquirePromise !== null) {
      return await this.acquirePromise;
    }

    this.acquirePromise = (async (): Promise<PublicDirHandle> => {
      try {
        const saveOptions = new picker.DocumentSaveOptions();
        saveOptions.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
        const documentViewPicker = new picker.DocumentViewPicker(ctx);
        const uris = await documentViewPicker.save(saveOptions);
        if (!uris || uris.length === 0 || !uris[0]) {
          throw new Error('DocumentViewPicker(DOWNLOAD) returned empty URI (cancelled or unsupported).');
        }
        const dirUri = uris[0];
        const uriObj = new fileUri.FileUri(dirUri);
        const dirPath = uriObj.path;
        if (!dirPath || dirPath.length === 0) {
          throw new Error(`Failed to resolve filesystem path from URI: ${dirUri}`);
        }
        const handle: PublicDirHandle = { uri: dirUri, path: dirPath };
        this.cachedDir = handle;
        await this.savePersistedDir(ctx, handle);
        hilog.info(DOMAIN, TAG, 'Acquired public Download directory: %{public}s (uri=%{public}s)', dirPath, dirUri);
        return handle;
      } finally {
        this.acquirePromise = null;
      }
    })();

    return await this.acquirePromise;
  }

  pathToUri(absPath: string): string {
    try {
      return fileUri.getUriFromPath(absPath);
    } catch (_e) {
      return absPath;
    }
  }

  exists(absPath: string): boolean {
    try {
      return fs.accessSync(absPath);
    } catch (_e) {
      return false;
    }
  }

  isDirectory(absPath: string): boolean {
    try {
      return fs.statSync(absPath).isDirectory();
    } catch (_e) {
      return false;
    }
  }

  statFile(absPath: string): PublicFileStat {
    const st = fs.statSync(absPath);
    const stat: PublicFileStat = {
      size: st.size,
      mtime: st.mtime,
      isDirectory: st.isDirectory()
    };
    return stat;
  }

  ensureDir(dirPath: string): void {
    const clean = dirPath.replace(/\/+$/, '');
    if (!clean || clean === '/') {
      return;
    }
    try {
      if (fs.accessSync(clean)) {
        return;
      }
    } catch (_e) {}

    const lastSlash = clean.lastIndexOf('/');
    if (lastSlash > 0) {
      this.ensureDir(clean.substring(0, lastSlash));
    }
    try {
      fs.mkdirSync(clean);
    } catch (_mkErr) {
      // ignore if already exists
    }
  }

  writeText(absPath: string, content: string, append: boolean): number {
    const parentEnd = absPath.lastIndexOf('/');
    if (parentEnd > 0) {
      this.ensureDir(absPath.substring(0, parentEnd));
    }
    const mode = append
      ? (fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND)
      : (fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    const f = fs.openSync(absPath, mode);
    try {
      const encoded = buffer.from(content, 'utf-8');
      fs.writeSync(f.fd, encoded.buffer);
      return encoded.length;
    } finally {
      fs.closeSync(f);
    }
  }

  readText(absPath: string): string {
    const st = fs.statSync(absPath);
    if (st.size === 0) {
      return '';
    }
    const f = fs.openSync(absPath, fs.OpenMode.READ_ONLY);
    try {
      const buf = new ArrayBuffer(st.size);
      const readLen = fs.readSync(f.fd, buf);
      return buffer.from(buf, 0, readLen).toString('utf-8');
    } finally {
      fs.closeSync(f);
    }
  }

  writeBytes(absPath: string, data: ArrayBuffer): number {
    const parentEnd = absPath.lastIndexOf('/');
    if (parentEnd > 0) {
      this.ensureDir(absPath.substring(0, parentEnd));
    }
    const f = fs.openSync(absPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      if (data.byteLength > 0) {
        fs.writeSync(f.fd, data);
      }
      return data.byteLength;
    } finally {
      fs.closeSync(f);
    }
  }

  private streamCopyFd(srcFd: number, dstFd: number): number {
    const chunk = new ArrayBuffer(COPY_CHUNK_BYTES);
    let total = 0;
    while (true) {
      const n = fs.readSync(srcFd, chunk);
      if (n <= 0) {
        break;
      }
      fs.writeSync(dstFd, chunk, { length: n });
      total += n;
    }
    return total;
  }

  copyPathToPath(srcPath: string, dstPath: string): number {
    const parentEnd = dstPath.lastIndexOf('/');
    if (parentEnd > 0) {
      this.ensureDir(dstPath.substring(0, parentEnd));
    }
    const srcFile = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
    let dstFile: fs.File | null = null;
    try {
      dstFile = fs.openSync(dstPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      return this.streamCopyFd(srcFile.fd, dstFile.fd);
    } finally {
      fs.closeSync(srcFile);
      if (dstFile !== null) {
        fs.closeSync(dstFile);
      }
    }
  }

  copyPathToUri(srcPath: string, dstUri: string): number {
    const srcFile = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
    let dstFile: fs.File | null = null;
    try {
      dstFile = fs.openSync(dstUri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      return this.streamCopyFd(srcFile.fd, dstFile.fd);
    } finally {
      fs.closeSync(srcFile);
      if (dstFile !== null) {
        fs.closeSync(dstFile);
      }
    }
  }

  copyUriToPath(srcUri: string, dstPath: string): number {
    const parentEnd = dstPath.lastIndexOf('/');
    if (parentEnd > 0) {
      this.ensureDir(dstPath.substring(0, parentEnd));
    }
    const srcFile = fs.openSync(srcUri, fs.OpenMode.READ_ONLY);
    let dstFile: fs.File | null = null;
    try {
      dstFile = fs.openSync(dstPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      return this.streamCopyFd(srcFile.fd, dstFile.fd);
    } finally {
      fs.closeSync(srcFile);
      if (dstFile !== null) {
        fs.closeSync(dstFile);
      }
    }
  }

  listDir(dirPath: string): string[] {
    return fs.listFileSync(dirPath);
  }

  deleteFile(absPath: string): void {
    fs.unlinkSync(absPath);
  }

  deleteDirRecursive(absPath: string): void {
    fs.rmdirSync(absPath);
  }

  async saveToGallery(items: GallerySaveItem[]): Promise<string[]> {
    const ctx = this.getAbilityContext();
    if (!ctx) {
      throw new Error('UIAbilityContext is unavailable; please open Swai in the foreground first.');
    }
    const helper = photoAccessHelper.getPhotoAccessHelper(ctx);
    const srcUris: string[] = [];
    const configs: photoAccessHelper.PhotoCreationConfig[] = [];
    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      srcUris.push(fileUri.getUriFromPath(item.sourcePath));
      const cfg: photoAccessHelper.PhotoCreationConfig = {
        title: item.title,
        fileNameExtension: item.extension,
        photoType: item.isVideo ? photoAccessHelper.PhotoType.VIDEO : photoAccessHelper.PhotoType.IMAGE
      };
      configs.push(cfg);
    }

    const destUris = await helper.showAssetsCreationDialog(srcUris, configs);
    if (!destUris || destUris.length === 0) {
      return [];
    }

    const saved: string[] = [];
    const count = Math.min(destUris.length, items.length);
    for (let i = 0; i < count; i++) {
      const dstUri = destUris[i];
      if (!dstUri || dstUri.length === 0) {
        continue;
      }
      this.copyPathToUri(items[i].sourcePath, dstUri);
      saved.push(dstUri);
    }
    return saved;
  }

  async saveAsDialog(suggestedNames: string[], suffixes?: string[]): Promise<string[]> {
    const ctx = this.getAbilityContext();
    if (!ctx) {
      throw new Error('UIAbilityContext is unavailable; please open Swai in the foreground first.');
    }
    const saveOptions = new picker.DocumentSaveOptions();
    saveOptions.pickerMode = picker.DocumentPickerMode.DEFAULT;
    if (suggestedNames.length > 0) {
      saveOptions.newFileNames = suggestedNames;
    }
    if (suffixes && suffixes.length > 0) {
      saveOptions.fileSuffixChoices = suffixes;
    }
    const documentViewPicker = new picker.DocumentViewPicker(ctx);
    return await documentViewPicker.save(saveOptions);
  }

  async pickDocuments(maxCount: number, suffixes?: string[]): Promise<string[]> {
    const ctx = this.getAbilityContext();
    if (!ctx) {
      throw new Error('UIAbilityContext is unavailable; please open Swai in the foreground first.');
    }
    const selectOptions = new picker.DocumentSelectOptions();
    selectOptions.maxSelectNumber = maxCount;
    if (suffixes && suffixes.length > 0) {
      selectOptions.fileSuffixFilters = suffixes;
    }
    const documentViewPicker = new picker.DocumentViewPicker(ctx);
    return await documentViewPicker.select(selectOptions);
  }

  async pickPhotos(maxCount: number, mediaType: 'image' | 'video' | 'all'): Promise<string[]> {
    const selectOptions = new photoAccessHelper.PhotoSelectOptions();
    selectOptions.maxSelectNumber = maxCount;
    if (mediaType === 'image') {
      selectOptions.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    } else if (mediaType === 'video') {
      selectOptions.MIMEType = photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE;
    } else {
      selectOptions.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE;
    }
    const photoPicker = new photoAccessHelper.PhotoViewPicker();
    const res = await photoPicker.select(selectOptions);
    return res?.photoUris ?? [];
  }
}

export class PublicFileTool {
  private static readonly defaultBackend: DefaultPublicFileBackend = new DefaultPublicFileBackend();
  private static customBackend: PublicFileBackend | null = null;

  static setCustomBackend(backend: PublicFileBackend | null): void {
    PublicFileTool.customBackend = backend;
  }

  private static getBackend(): PublicFileBackend {
    return PublicFileTool.customBackend ?? PublicFileTool.defaultBackend;
  }

  static getDefinition(): ToolDefinition {
    const props: Record<string, ToolProperty> = {
      'action': new ToolProperty(
        'string',
        'Operation: get_public_dir, write_text, read_text, write_binary, export_file, list_files, delete_file, save_to_gallery, save_as, pick_files.'
      ),
      'path': new ToolProperty('string', 'Relative path inside the public Download/<bundleName>/ directory (e.g. "notes/report.md", "images/poster.png").'),
      'content': new ToolProperty('string', 'UTF-8 text content for write_text or save_as.'),
      'append': new ToolProperty('boolean', 'For write_text: append to existing file instead of overwriting (default false).'),
      'base64': new ToolProperty('string', 'Base64-encoded binary content (supports data URL prefix) for write_binary, save_to_gallery, or save_as.'),
      'source_path': new ToolProperty('string', 'Source file path in Swai workspace or public directory (for export_file, save_to_gallery, save_as).'),
      'source_paths': new ToolProperty('array', 'Multiple source file paths for batch save_to_gallery.'),
      'dest_path': new ToolProperty('string', 'Destination relative path inside public directory (for export_file or write_binary).'),
      'filename': new ToolProperty('string', 'Suggested filename (for save_as or base64 save_to_gallery).'),
      'subpath': new ToolProperty('string', 'Optional subdirectory inside public directory for list_files.'),
      'recursive': new ToolProperty('boolean', 'For list_files or delete_file on a directory (default false).'),
      'max_chars': new ToolProperty('number', 'For read_text: max UTF-8 characters to return (default 12000).'),
      'mode': new ToolProperty('string', 'For pick_files: "document" (default) or "photo".'),
      'media_type': new ToolProperty('string', 'For pick_files(mode="photo"): "image" (default), "video", or "all".'),
      'max_count': new ToolProperty('number', 'For pick_files: max items to select (default 5, range 1-20).'),
      'suffixes': new ToolProperty('array', 'Optional file suffix filters for pick_files or save_as (e.g. [".pdf", ".md"]).')
    };
    const params = new ToolParameters(props, ['action']);
    const func = new ToolFunctionDefinition(
      'files',
      'Read/write files visible in HarmonyOS System File Manager (Download/<bundleName>/) and save images/videos to System Gallery (图库) via official CoreFileKit & MediaLibraryKit APIs.',
      params
    );
    return new ToolDefinition(func);
  }

  private static fail(toolCallId: string, message: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'files',
      output: '',
      error: message,
      isError: true
    };
  }

  private static ok(toolCallId: string, output: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'files',
      output: output,
      isError: false
    };
  }

  private static fileManagerLocationHint(publicDirPath: string, relativePath?: string): string {
    const bundleName = AgentWorkspace.getInstance().getBundleName() || 'com.shuwei.shellbridge';
    const tail = (relativePath && relativePath.length > 0) ? `/${relativePath}` : '';
    return `文件管理 → 浏览 → 我的手机 → Download → ${bundleName}${tail} (path: ${publicDirPath}${tail})`;
  }

  private static resolveWorkspaceOrPublicSource(
    backend: PublicFileBackend,
    rawSource: string,
    publicRoot?: string
  ): string | null {
    const trimmed = rawSource.trim();
    if (trimmed.length === 0) {
      return null;
    }
    const lower = trimmed.toLowerCase();
    if (publicRoot && (lower.startsWith('download://') || lower.startsWith('public://') || lower.startsWith('files://'))) {
      const sub = normalizePublicSubpath(trimmed);
      if (sub && sub.length > 0) {
        const candidate = `${publicRoot}/${sub}`;
        if (backend.exists(candidate)) {
          return candidate;
        }
      }
    }
    const wsPath = AgentWorkspace.getInstance().resolvePath(trimmed);
    if (backend.exists(wsPath)) {
      return wsPath;
    }
    if (backend.exists(trimmed)) {
      return trimmed;
    }
    if (publicRoot) {
      const sub = normalizePublicSubpath(trimmed);
      if (sub && sub.length > 0) {
        const candidate = `${publicRoot}/${sub}`;
        if (backend.exists(candidate)) {
          return candidate;
        }
      }
    }
    return null;
  }

  private static collectEntries(
    backend: PublicFileBackend,
    rootPath: string,
    relPrefix: string,
    recursive: boolean,
    out: PublicFileEntry[]
  ): void {
    if (out.length >= MAX_LIST_ENTRIES) {
      return;
    }
    const currentDir = relPrefix.length > 0 ? `${rootPath}/${relPrefix}` : rootPath;
    const names = backend.listDir(currentDir);
    names.sort();
    for (let i = 0; i < names.length; i++) {
      if (out.length >= MAX_LIST_ENTRIES) {
        break;
      }
      const name = names[i];
      if (!name || name.startsWith('.swai_probe_')) {
        continue;
      }
      const rel = relPrefix.length > 0 ? `${relPrefix}/${name}` : name;
      const abs = `${currentDir}/${name}`;
      try {
        const st = backend.statFile(abs);
        out.push({
          name: name,
          relativePath: rel,
          isDirectory: st.isDirectory,
          size: st.size,
          mtime: st.mtime
        });
        if (recursive && st.isDirectory) {
          PublicFileTool.collectEntries(backend, rootPath, rel, true, out);
        }
      } catch (_stErr) {
        // skip unreadable entry
      }
    }
  }

  private static parseStringArray(raw: Object | undefined): string[] | undefined {
    if (!Array.isArray(raw)) {
      return undefined;
    }
    const arr = raw as Object[];
    const res: string[] = [];
    for (let i = 0; i < arr.length; i++) {
      const s = typeof arr[i] === 'string' ? (arr[i] as string).trim() : '';
      if (s.length > 0) {
        res.push(s);
      }
    }
    return res.length > 0 ? res : undefined;
  }

  private static formatError(action: string, err: Object): string {
    const bErr = err as BusinessError;
    if (bErr && bErr.code !== undefined) {
      return `Public file action "${action}" failed (code ${bErr.code}): ${bErr.message ?? `${err}`}`;
    }
    return `Public file action "${action}" failed: ${err}`;
  }

  static async execute(toolCallId: string, args: Record<string, Object>): Promise<ToolResult> {
    const action = typeof args['action'] === 'string' ? (args['action'] as string).trim().toLowerCase() : '';
    if (action.length === 0) {
      return PublicFileTool.fail(toolCallId, 'Missing required argument: action');
    }

    const backend = PublicFileTool.getBackend();

    try {
      switch (action) {
        case 'get_public_dir':
        case 'ensure_public_dir': {
          const force = args['force_refresh'] === true;
          const handle = await backend.acquireDownloadDir(force);
          const entries: PublicFileEntry[] = [];
          try {
            PublicFileTool.collectEntries(backend, handle.path, '', false, entries);
          } catch (_listErr) {
            // ignore empty/unreadable list
          }
          return PublicFileTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'get_public_dir',
              publicDir: handle.path,
              publicUri: handle.uri,
              fileManagerLocation: PublicFileTool.fileManagerLocationHint(handle.path),
              entryCount: entries.length,
              entries: entries.slice(0, 50)
            }, null, 2)
          );
        }

        case 'write_text': {
          const rawPath = typeof args['path'] === 'string' ? (args['path'] as string) : '';
          const relPath = normalizePublicSubpath(rawPath);
          if (relPath === null) {
            return PublicFileTool.fail(toolCallId, 'Invalid path: path traversal ("..") is not allowed.');
          }
          if (relPath.length === 0) {
            return PublicFileTool.fail(toolCallId, 'Missing required argument: path (relative file name inside Download/<bundleName>/).');
          }
          if (typeof args['content'] !== 'string') {
            return PublicFileTool.fail(toolCallId, 'Missing required string argument: content');
          }
          const content = args['content'] as string;
          const append = args['append'] === true;

          let handle = await backend.acquireDownloadDir(false);
          let absPath = `${handle.path}/${relPath}`;
          let bytesWritten = 0;
          try {
            bytesWritten = backend.writeText(absPath, content, append);
          } catch (_firstErr) {
            handle = await backend.acquireDownloadDir(true);
            absPath = `${handle.path}/${relPath}`;
            bytesWritten = backend.writeText(absPath, content, append);
          }

          return PublicFileTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'write_text',
              relativePath: relPath,
              absolutePath: absPath,
              uri: backend.pathToUri(absPath),
              bytesWritten: bytesWritten,
              append: append,
              fileManagerLocation: PublicFileTool.fileManagerLocationHint(handle.path, relPath)
            }, null, 2)
          );
        }

        case 'read_text': {
          const rawPath = typeof args['path'] === 'string' ? (args['path'] as string) : '';
          const relPath = normalizePublicSubpath(rawPath);
          if (relPath === null || relPath.length === 0) {
            return PublicFileTool.fail(toolCallId, 'Missing or invalid argument: path');
          }
          const handle = await backend.acquireDownloadDir(false);
          const absPath = `${handle.path}/${relPath}`;
          if (!backend.exists(absPath)) {
            return PublicFileTool.fail(toolCallId, `File not found in public directory: ${relPath}`);
          }
          if (backend.isDirectory(absPath)) {
            return PublicFileTool.fail(toolCallId, `Target is a directory, not a file: ${relPath}`);
          }
          const fullText = backend.readText(absPath);
          const maxChars = typeof args['max_chars'] === 'number' && Number.isFinite(args['max_chars'] as number)
            ? Math.max(200, Math.min(100000, Math.round(args['max_chars'] as number)))
            : 12000;
          const truncated = fullText.length > maxChars;
          const textOut = truncated ? fullText.substring(0, maxChars) : fullText;

          return PublicFileTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'read_text',
              relativePath: relPath,
              absolutePath: absPath,
              totalChars: fullText.length,
              truncated: truncated,
              content: textOut
            }, null, 2)
          );
        }

        case 'write_binary':
        case 'export_file': {
          const rawSrc = typeof args['source_path'] === 'string' ? (args['source_path'] as string).trim() : '';
          const rawB64 = typeof args['base64'] === 'string' ? (args['base64'] as string).trim() : '';
          if (rawSrc.length === 0 && rawB64.length === 0) {
            return PublicFileTool.fail(toolCallId, `${action} requires either "source_path" or "base64".`);
          }

          let rawDest = typeof args['dest_path'] === 'string' && (args['dest_path'] as string).trim().length > 0
            ? (args['dest_path'] as string).trim()
            : (typeof args['path'] === 'string' ? (args['path'] as string).trim() : '');
          if (rawDest.length === 0 && rawSrc.length > 0) {
            const parts = splitFileNameParts(rawSrc);
            rawDest = parts.fileName;
          }
          const relDest = normalizePublicSubpath(rawDest);
          if (relDest === null || relDest.length === 0) {
            return PublicFileTool.fail(toolCallId, 'Missing or invalid destination path (dest_path / path).');
          }

          let handle = await backend.acquireDownloadDir(false);
          let dstAbs = `${handle.path}/${relDest}`;
          let bytesWritten = 0;

          if (rawSrc.length > 0) {
            const resolvedSrc = PublicFileTool.resolveWorkspaceOrPublicSource(backend, rawSrc, handle.path);
            if (!resolvedSrc) {
              return PublicFileTool.fail(toolCallId, `Source file not found: ${rawSrc}`);
            }
            if (backend.isDirectory(resolvedSrc)) {
              return PublicFileTool.fail(toolCallId, `Source path is a directory, expected a file: ${rawSrc}`);
            }
            try {
              bytesWritten = backend.copyPathToPath(resolvedSrc, dstAbs);
            } catch (_firstErr) {
              handle = await backend.acquireDownloadDir(true);
              dstAbs = `${handle.path}/${relDest}`;
              bytesWritten = backend.copyPathToPath(resolvedSrc, dstAbs);
            }
          } else {
            const cleanedB64 = stripBase64DataUrl(rawB64);
            const decoded = buffer.from(cleanedB64, 'base64');
            try {
              bytesWritten = backend.writeBytes(dstAbs, decoded.buffer);
            } catch (_firstErr) {
              handle = await backend.acquireDownloadDir(true);
              dstAbs = `${handle.path}/${relDest}`;
              bytesWritten = backend.writeBytes(dstAbs, decoded.buffer);
            }
          }

          return PublicFileTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: action,
              relativePath: relDest,
              absolutePath: dstAbs,
              uri: backend.pathToUri(dstAbs),
              bytesWritten: bytesWritten,
              fileManagerLocation: PublicFileTool.fileManagerLocationHint(handle.path, relDest)
            }, null, 2)
          );
        }

        case 'list_files': {
          const rawSub = typeof args['subpath'] === 'string'
            ? (args['subpath'] as string)
            : (typeof args['path'] === 'string' ? (args['path'] as string) : '');
          const relSub = normalizePublicSubpath(rawSub);
          if (relSub === null) {
            return PublicFileTool.fail(toolCallId, 'Invalid subpath: path traversal ("..") is not allowed.');
          }
          const recursive = args['recursive'] === true;
          const handle = await backend.acquireDownloadDir(false);
          const targetDir = relSub.length > 0 ? `${handle.path}/${relSub}` : handle.path;
          if (!backend.exists(targetDir)) {
            return PublicFileTool.fail(toolCallId, `Directory does not exist in public folder: ${relSub || '/'}`);
          }
          if (!backend.isDirectory(targetDir)) {
            return PublicFileTool.fail(toolCallId, `Target is not a directory: ${relSub}`);
          }
          const entries: PublicFileEntry[] = [];
          PublicFileTool.collectEntries(backend, handle.path, relSub, recursive, entries);
          return PublicFileTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'list_files',
              publicDir: handle.path,
              subpath: relSub,
              count: entries.length,
              truncated: entries.length >= MAX_LIST_ENTRIES,
              fileManagerLocation: PublicFileTool.fileManagerLocationHint(handle.path, relSub),
              entries: entries
            }, null, 2)
          );
        }

        case 'delete_file': {
          const rawPath = typeof args['path'] === 'string' ? (args['path'] as string) : '';
          const relPath = normalizePublicSubpath(rawPath);
          if (relPath === null) {
            return PublicFileTool.fail(toolCallId, 'Invalid path: path traversal ("..") is not allowed.');
          }
          if (relPath.length === 0) {
            return PublicFileTool.fail(toolCallId, 'Refusing to delete the public Download root directory itself.');
          }
          const handle = await backend.acquireDownloadDir(false);
          const absPath = `${handle.path}/${relPath}`;
          if (!backend.exists(absPath)) {
            return PublicFileTool.fail(toolCallId, `Target not found in public directory: ${relPath}`);
          }
          if (backend.isDirectory(absPath)) {
            if (args['recursive'] !== true) {
              return PublicFileTool.fail(
                toolCallId,
                `Target "${relPath}" is a directory. Pass recursive=true to delete a directory.`
              );
            }
            backend.deleteDirRecursive(absPath);
          } else {
            backend.deleteFile(absPath);
          }
          return PublicFileTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'delete_file',
              deletedRelativePath: relPath
            }, null, 2)
          );
        }

        case 'save_to_gallery': {
          const items: GallerySaveItem[] = [];
          const tempFilesToClean: string[] = [];

          const rawPaths = PublicFileTool.parseStringArray(args['source_paths']);
          const rawSingle = typeof args['source_path'] === 'string' ? (args['source_path'] as string).trim() : '';
          const rawB64 = typeof args['base64'] === 'string' ? (args['base64'] as string).trim() : '';

          // Try to resolve public dir if cached/available (optional, do not force picker for gallery-only save)
          let publicRoot: string | undefined = undefined;
          const allSources: string[] = [];
          if (rawPaths && rawPaths.length > 0) {
            for (let i = 0; i < rawPaths.length; i++) {
              allSources.push(rawPaths[i]);
            }
          } else if (rawSingle.length > 0) {
            allSources.push(rawSingle);
          }

          if (allSources.length === 0 && rawB64.length === 0) {
            return PublicFileTool.fail(toolCallId, 'save_to_gallery requires source_path, source_paths, or base64.');
          }

          const hasPublicRef = allSources.some((p: string) => {
            const l = p.toLowerCase();
            return l.startsWith('download://') || l.startsWith('public://') || l.startsWith('files://');
          });
          if (hasPublicRef) {
            const h = await backend.acquireDownloadDir(false);
            publicRoot = h.path;
          }

          try {
            if (allSources.length > 0) {
              for (let i = 0; i < allSources.length; i++) {
                const src = PublicFileTool.resolveWorkspaceOrPublicSource(backend, allSources[i], publicRoot);
                if (!src) {
                  return PublicFileTool.fail(toolCallId, `Source media file not found: ${allSources[i]}`);
                }
                const parts = splitFileNameParts(src);
                const ext = parts.extension.length > 0 ? parts.extension : 'png';
                const customTitle = (allSources.length === 1 && typeof args['filename'] === 'string' && (args['filename'] as string).trim().length > 0)
                  ? splitFileNameParts(args['filename'] as string).title
                  : parts.title;
                items.push({
                  sourcePath: src,
                  title: sanitizeFileName(customTitle, `swai_${Date.now()}_${i}`),
                  extension: ext,
                  isVideo: isVideoExtension(ext)
                });
              }
            } else {
              const rawName = typeof args['filename'] === 'string' && (args['filename'] as string).trim().length > 0
                ? (args['filename'] as string).trim()
                : `swai_image_${Date.now()}.png`;
              const parts = splitFileNameParts(rawName);
              const ext = parts.extension.length > 0 ? parts.extension : 'png';
              const tmpPath = `${AgentWorkspace.getInstance().getWorkspaceRoot()}/.tmp/gallery_${Date.now()}.${ext}`;
              const decoded = buffer.from(stripBase64DataUrl(rawB64), 'base64');
              backend.writeBytes(tmpPath, decoded.buffer);
              tempFilesToClean.push(tmpPath);
              items.push({
                sourcePath: tmpPath,
                title: sanitizeFileName(parts.title, `swai_image_${Date.now()}`),
                extension: ext,
                isVideo: isVideoExtension(ext)
              });
            }

            const savedUris = await backend.saveToGallery(items);
            if (savedUris.length === 0) {
              return PublicFileTool.ok(
                toolCallId,
                JSON.stringify({
                  ok: false,
                  action: 'save_to_gallery',
                  cancelled: true,
                  message: '用户取消了保存到系统图库的确认弹窗。'
                }, null, 2)
              );
            }

            return PublicFileTool.ok(
              toolCallId,
              JSON.stringify({
                ok: true,
                action: 'save_to_gallery',
                savedCount: savedUris.length,
                uris: savedUris,
                galleryHint: '已保存至系统「图库」相册，可直接在图库或微信/小红书发图中选取。'
              }, null, 2)
            );
          } finally {
            for (let i = 0; i < tempFilesToClean.length; i++) {
              try {
                backend.deleteFile(tempFilesToClean[i]);
              } catch (_cErr) {}
            }
          }
        }

        case 'save_as': {
          const rawSrc = typeof args['source_path'] === 'string' ? (args['source_path'] as string).trim() : '';
          const rawContent = typeof args['content'] === 'string' ? (args['content'] as string) : undefined;
          const rawB64 = typeof args['base64'] === 'string' ? (args['base64'] as string).trim() : '';

          if (rawSrc.length === 0 && rawContent === undefined && rawB64.length === 0) {
            return PublicFileTool.fail(toolCallId, 'save_as requires source_path, content, or base64.');
          }

          let suggestedName = typeof args['filename'] === 'string' ? (args['filename'] as string).trim() : '';
          if (suggestedName.length === 0 && rawSrc.length > 0) {
            suggestedName = splitFileNameParts(rawSrc).fileName;
          }
          if (suggestedName.length === 0) {
            suggestedName = rawB64.length > 0 ? `swai_file_${Date.now()}.bin` : `swai_note_${Date.now()}.txt`;
          }

          const suffixes = PublicFileTool.parseStringArray(args['suffixes']);
          const destUris = await backend.saveAsDialog([suggestedName], suffixes);
          if (!destUris || destUris.length === 0 || !destUris[0]) {
            return PublicFileTool.ok(
              toolCallId,
              JSON.stringify({
                ok: false,
                action: 'save_as',
                cancelled: true,
                message: '用户取消了「另存为」文件选择器。'
              }, null, 2)
            );
          }

          const destUri = destUris[0];
          let bytesWritten = 0;
          let stagedTmp = '';
          try {
            if (rawSrc.length > 0) {
              const resolvedSrc = PublicFileTool.resolveWorkspaceOrPublicSource(backend, rawSrc);
              if (!resolvedSrc) {
                return PublicFileTool.fail(toolCallId, `Source file not found: ${rawSrc}`);
              }
              bytesWritten = backend.copyPathToUri(resolvedSrc, destUri);
            } else if (rawContent !== undefined) {
              stagedTmp = `${AgentWorkspace.getInstance().getWorkspaceRoot()}/.tmp/saveas_${Date.now()}.tmp`;
              backend.writeText(stagedTmp, rawContent, false);
              bytesWritten = backend.copyPathToUri(stagedTmp, destUri);
            } else {
              stagedTmp = `${AgentWorkspace.getInstance().getWorkspaceRoot()}/.tmp/saveas_${Date.now()}.bin`;
              const decoded = buffer.from(stripBase64DataUrl(rawB64), 'base64');
              backend.writeBytes(stagedTmp, decoded.buffer);
              bytesWritten = backend.copyPathToUri(stagedTmp, destUri);
            }
          } finally {
            if (stagedTmp.length > 0) {
              try {
                backend.deleteFile(stagedTmp);
              } catch (_clErr) {}
            }
          }

          return PublicFileTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'save_as',
              uri: destUri,
              bytesWritten: bytesWritten
            }, null, 2)
          );
        }

        case 'pick_files': {
          const mode = typeof args['mode'] === 'string' ? (args['mode'] as string).trim().toLowerCase() : 'document';
          const rawMax = typeof args['max_count'] === 'number' && Number.isFinite(args['max_count'] as number)
            ? Math.round(args['max_count'] as number)
            : 5;
          const maxCount = Math.max(1, Math.min(20, rawMax));
          let uris: string[] = [];

          if (mode === 'photo' || mode === 'image' || mode === 'gallery') {
            const rawMt = typeof args['media_type'] === 'string' ? (args['media_type'] as string).trim().toLowerCase() : 'image';
            const mediaType: 'image' | 'video' | 'all' = rawMt === 'video' ? 'video' : (rawMt === 'all' ? 'all' : 'image');
            uris = await backend.pickPhotos(maxCount, mediaType);
          } else {
            const suffixes = PublicFileTool.parseStringArray(args['suffixes']);
            uris = await backend.pickDocuments(maxCount, suffixes);
          }

          if (!uris || uris.length === 0) {
            return PublicFileTool.ok(
              toolCallId,
              JSON.stringify({
                ok: false,
                action: 'pick_files',
                cancelled: true,
                count: 0,
                files: []
              }, null, 2)
            );
          }

          const importsDir = `${AgentWorkspace.getInstance().getWorkspaceRoot()}/imports`;
          backend.ensureDir(importsDir);
          const imported: ImportedFileInfo[] = [];

          for (let i = 0; i < uris.length; i++) {
            const u = uris[i];
            let baseName = `imported_${Date.now()}_${i}`;
            try {
              const decodedUri = decodeURIComponent(u);
              const parts = splitFileNameParts(decodedUri);
              if (parts.fileName.length > 0) {
                baseName = sanitizeFileName(parts.fileName, baseName);
              }
            } catch (_dErr) {}

            let dstPath = `${importsDir}/${baseName}`;
            if (backend.exists(dstPath)) {
              const parts = splitFileNameParts(baseName);
              const extSuffix = parts.extension.length > 0 ? `.${parts.extension}` : '';
              dstPath = `${importsDir}/${parts.title}_${Date.now()}_${i}${extSuffix}`;
            }

            const size = backend.copyUriToPath(u, dstPath);
            imported.push({
              originalUri: u,
              workspacePath: dstPath,
              name: splitFileNameParts(dstPath).fileName,
              size: size
            });
          }

          return PublicFileTool.ok(
            toolCallId,
            JSON.stringify({
              ok: true,
              action: 'pick_files',
              mode: mode,
              count: imported.length,
              files: imported
            }, null, 2)
          );
        }

        default:
          return PublicFileTool.fail(
            toolCallId,
            `Unsupported files action: "${action}". Valid actions: get_public_dir, write_text, read_text, write_binary, export_file, list_files, delete_file, save_to_gallery, save_as, pick_files.`
          );
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'PublicFileTool error: %{public}s', `${err}`);
      return PublicFileTool.fail(toolCallId, PublicFileTool.formatError(action, err as Object));
    }
  }
}
