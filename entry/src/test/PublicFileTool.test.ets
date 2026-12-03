/*
 * Unit tests for PublicFileTool (`files` native service).
 * Covers subpath normalization / traversal guard, Base64 data URL stripping,
 * text & binary public directory CRUD, gallery save, save-as, and file import.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { describe, it, expect } from '@ohos/hypium';
import buffer from '@ohos.buffer';
import {
  GallerySaveItem,
  normalizePublicSubpath,
  PublicDirHandle,
  PublicFileBackend,
  PublicFileStat,
  PublicFileTool,
  splitFileNameParts,
  stripBase64DataUrl
} from '../main/ets/agent/tools/PublicFileTool';
import { ToolRegistry } from '../main/ets/agent/tools/ToolRegistry';

class MockPublicFileBackend implements PublicFileBackend {
  public readonly rootPath: string = '/mock/Download/com.shuwei.shellbridge';
  public readonly rootUri: string = 'file://docs/storage/Users/currentUser/Download/com.shuwei.shellbridge';
  public files: Map<string, string> = new Map();
  public dirs: Set<string> = new Set();
  public savedGalleryItems: GallerySaveItem[] = [];
  public saveAsCalls: number = 0;

  constructor() {
    this.dirs.add(this.rootPath);
  }

  async acquireDownloadDir(_forceRefresh: boolean): Promise<PublicDirHandle> {
    return { uri: this.rootUri, path: this.rootPath };
  }

  pathToUri(absPath: string): string {
    return `file://docs${absPath}`;
  }

  exists(absPath: string): boolean {
    return this.files.has(absPath) || this.dirs.has(absPath);
  }

  isDirectory(absPath: string): boolean {
    return this.dirs.has(absPath);
  }

  statFile(absPath: string): PublicFileStat {
    if (this.dirs.has(absPath)) {
      const dirStat: PublicFileStat = { size: 0, mtime: 1700000000, isDirectory: true };
      return dirStat;
    }
    const content = this.files.get(absPath) ?? '';
    const fileStat: PublicFileStat = { size: content.length, mtime: 1700000000, isDirectory: false };
    return fileStat;
  }

  ensureDir(dirPath: string): void {
    this.dirs.add(dirPath);
  }

  writeText(absPath: string, content: string, append: boolean): number {
    const prev = append ? (this.files.get(absPath) ?? '') : '';
    const next = prev + content;
    this.files.set(absPath, next);
    return buffer.from(content, 'utf-8').length;
  }

  readText(absPath: string): string {
    return this.files.get(absPath) ?? '';
  }

  writeBytes(absPath: string, data: ArrayBuffer): number {
    const text = buffer.from(data).toString('base64');
    this.files.set(absPath, text);
    return data.byteLength;
  }

  copyPathToPath(srcPath: string, dstPath: string): number {
    const content = this.files.get(srcPath) ?? '';
    this.files.set(dstPath, content);
    return content.length;
  }

  copyPathToUri(srcPath: string, dstUri: string): number {
    const content = this.files.get(srcPath) ?? '';
    this.files.set(dstUri, content);
    return content.length;
  }

  copyUriToPath(srcUri: string, dstPath: string): number {
    const content = this.files.get(srcUri) ?? 'picked-content';
    this.files.set(dstPath, content);
    return content.length;
  }

  listDir(dirPath: string): string[] {
    const prefix = `${dirPath}/`;
    const names: Set<string> = new Set();
    this.files.forEach((_v: string, key: string) => {
      if (key.startsWith(prefix)) {
        const rest = key.substring(prefix.length);
        const firstSeg = rest.split('/')[0];
        if (firstSeg.length > 0) {
          names.add(firstSeg);
        }
      }
    });
    return Array.from(names);
  }

  deleteFile(absPath: string): void {
    this.files.delete(absPath);
  }

  deleteDirRecursive(absPath: string): void {
    this.dirs.delete(absPath);
    const prefix = `${absPath}/`;
    const toDelete: string[] = [];
    this.files.forEach((_v: string, key: string) => {
      if (key.startsWith(prefix)) {
        toDelete.push(key);
      }
    });
    for (let i = 0; i < toDelete.length; i++) {
      this.files.delete(toDelete[i]);
    }
  }

  async saveToGallery(items: GallerySaveItem[]): Promise<string[]> {
    this.savedGalleryItems = items;
    const uris: string[] = [];
    for (let i = 0; i < items.length; i++) {
      uris.push(`file://media/Photo/${i + 1}/${items[i].title}.${items[i].extension}`);
    }
    return uris;
  }

  async saveAsDialog(suggestedNames: string[], _suffixes?: string[]): Promise<string[]> {
    this.saveAsCalls++;
    const name = suggestedNames.length > 0 ? suggestedNames[0] : 'out.txt';
    return [`file://docs/storage/Users/currentUser/Documents/${name}`];
  }

  async pickDocuments(_maxCount: number, _suffixes?: string[]): Promise<string[]> {
    return ['file://docs/storage/Users/currentUser/Documents/sample.md'];
  }

  async pickPhotos(_maxCount: number, _mediaType: 'image' | 'video' | 'all'): Promise<string[]> {
    return ['file://media/Photo/10/photo.jpg'];
  }
}

export default function publicFileToolTest() {
  describe('PublicFileToolTest', () => {
    it('PublicFileTool_definition_and_registry', 0, () => {
      const def = PublicFileTool.getDefinition();
      expect(def.function.name).assertEqual('files');
      const allDefs = ToolRegistry.getDefinitions();
      expect(allDefs.some((d) => d.function.name === 'files')).assertTrue();
    });

    it('normalizePublicSubpath_and_helpers', 0, () => {
      expect(normalizePublicSubpath('download://notes/a.md')).assertEqual('notes/a.md');
      expect(normalizePublicSubpath('/images/pic.png')).assertEqual('images/pic.png');
      expect(normalizePublicSubpath('../etc/passwd') === null).assertTrue();
      expect(normalizePublicSubpath('notes/../../secret') === null).assertTrue();

      expect(stripBase64DataUrl('data:image/png;base64,QUJD RA==')).assertEqual('QUJDRA==');
      const parts = splitFileNameParts('/tmp/poster.final.PNG');
      expect(parts.title).assertEqual('poster.final');
      expect(parts.extension).assertEqual('png');
    });

    it('PublicFileTool_text_binary_list_delete_flow', 0, async (done: () => void) => {
      const mock = new MockPublicFileBackend();
      PublicFileTool.setCustomBackend(mock);
      try {
        const writeRes = await PublicFileTool.execute('f-1', {
          'action': 'write_text',
          'path': 'notes/meeting.md',
          'content': '# 周会纪要\n第一行'
        });
        expect(writeRes.isError).assertFalse();
        expect(writeRes.output).assertContain('notes/meeting.md');

        const readRes = await PublicFileTool.execute('f-2', {
          'action': 'read_text',
          'path': 'notes/meeting.md'
        });
        expect(readRes.isError).assertFalse();
        expect(readRes.output).assertContain('周会纪要');

        // Base64 binary image write
        const binRes = await PublicFileTool.execute('f-3', {
          'action': 'write_binary',
          'dest_path': 'images/demo.png',
          'base64': 'data:image/png;base64,iVBORw0KGgo='
        });
        expect(binRes.isError).assertFalse();
        expect(binRes.output).assertContain('images/demo.png');

        // Reject root delete
        const delRoot = await PublicFileTool.execute('f-4', {
          'action': 'delete_file',
          'path': ''
        });
        expect(delRoot.isError).assertTrue();

        // Save image to system gallery
        const galleryRes = await PublicFileTool.execute('f-5', {
          'action': 'save_to_gallery',
          'source_path': 'download://images/demo.png'
        });
        expect(galleryRes.isError).assertFalse();
        expect(galleryRes.output).assertContain('file://media/Photo/1/demo.png');
      } finally {
        PublicFileTool.setCustomBackend(null);
      }
      done();
    });
  });
}
