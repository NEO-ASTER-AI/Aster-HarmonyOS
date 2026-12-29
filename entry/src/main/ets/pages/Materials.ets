import { fileIo as fs, picker, fileUri } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { FileInput, Download } from './RemoteHost';

export interface Staged {
  file: FileInput;
  length: number;
  excerpt: string;
  picture: boolean;
}

async function digest(bytes: Uint8Array): Promise<string> {
  try {
    const md = cryptoFramework.createMd('SHA256');
    await md.update({ data: bytes });
    const hash = await md.digest();
    let hex = '';
    for (const b of hash.data) hex += b.toString(16).padStart(2, '0');
    return hex;
  } catch (_) { throw new Error('无法计算文件摘要'); }
}

async function openFile(uri: string, options: number): Promise<fs.File> {
  try { return await fs.open(uri, options); }
  catch (_) { throw new Error('请检查文件访问权限'); }
}

async function closeFile(file: fs.File): Promise<void> {
  try { await fs.close(file); }
  catch (_) { throw new Error('未能关闭文件'); }
}

async function read(uri: string, limit: number): Promise<Uint8Array> {
  const file = await openFile(uri, fs.OpenMode.READ_ONLY);
  try {
    const bytes = new Uint8Array(limit);
    const chunk = new ArrayBuffer(32768);
    let total = 0;
    while (true) {
      const count = await fs.read(file.fd, chunk);
      if (count === 0) break;
      if (total + count > limit) throw new Error('文件大小超出上限');
      bytes.set(new Uint8Array(chunk, 0, count), total);
      total += count;
    }
    return bytes.slice(0, total);
  } catch (_) { throw new Error('文件超出上限或无法读取'); }
  finally {
    await closeFile(file);
  }
}

function valid(name: string): void {
  if (!name.trim().length || name === '.' || name === '..' || /[\/\\:\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(name) ||
    util.TextEncoder.create('utf-8').encodeInto(name).length > 240) {
    throw new Error('文件名无效或过长');
  }
}

export async function verified(blob: Download, expected: string = ''): Promise<Uint8Array> {
  if (blob.base64.length > 5592408) throw new Error('文件超出上限');
  const data = new util.Base64Helper().decodeSync(blob.base64);
  if (data.length > 4194304 || (expected.length && blob.sha256 !== expected) || await digest(data) !== blob.sha256) {
    throw new Error('文件校验失败');
  }
  return data;
}

export async function pickFile(context: common.UIAbilityContext, limit: number): Promise<FileInput | undefined> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  const urls = await new picker.DocumentViewPicker(context).select(options);
  if (urls.length === 0) return undefined;
  const name = new fileUri.FileUri(urls[0]).name;
  valid(name);
  const bytes = await read(urls[0], limit);
  const file: FileInput = {
    name: name, sha256: await digest(bytes), base64: new util.Base64Helper().encodeToStringSync(bytes)
  };
  return file;
}

export async function stage(name: string, blob: Download, other: Staged[]): Promise<Staged> {
  valid(name);
  const data = await verified(blob);
  if (data.length === 0) throw new Error('请选择非空文件');
  let total = data.length;
  let text = 0;
  for (const item of other) {
    total += item.length;
    if (!item.picture) text += item.length;
    if (item.file.sha256 === blob.sha256 && item.file.name === name) throw new Error('附件已选中');
  }
  if (other.length >= 8 || total > 4194304) throw new Error('最多添加 8 个附件，合计不超过 4 MiB');
  let excerpt = '';
  const picture = (data[0] === 0x89 && data[1] === 80 && data[2] === 78 && data[3] === 71) ||
    (data[0] === 255 && data[1] === 216 && data[2] === 255);
  if (picture) {
    const source = image.createImageSource(data.slice().buffer as ArrayBuffer);
    if (!source) throw new Error('无法解析图片');
    try {
      const info = await source.getImageInfo(0);
      if (!info || info.size.width > 8192 || info.size.height > 8192 ||
        info.size.height * info.size.width > 16777216) throw new Error('图片尺寸超限');
      excerpt = info.size.width.toString() + ' × ' + info.size.height.toString();
    } finally {
      await source.release();
    }
  } else {
    if (text + data.length > 262144 || data.includes(0)) throw new Error('支持 PNG、JPEG 和合计 256 KiB 的文本');
    excerpt = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(data).slice(0, 1800);
  }
  const file: FileInput = {name: name, base64: blob.base64, sha256: blob.sha256};
  return { file: file, picture: picture, length: data.length, excerpt: excerpt };
}

export async function saveFile(context: common.UIAbilityContext, name: string, blob: Download,
  expected: string = ''): Promise<void> {
  valid(name);
  const data = await verified(blob, expected);
  const options = new picker.DocumentSaveOptions();
  options.newFileNames = [name];
  const urls = await new picker.DocumentViewPicker(context).save(options);
  if (urls.length === 0) return;
  const file = await openFile(urls[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    let index = 0;
    while (index < data.length) {
      const count = await fs.write(file.fd, data.slice(index, index + 65536).buffer as ArrayBuffer);
      if (count <= 0) throw new Error('保存文件失败');
      index += count;
    }
    await fs.fsync(file.fd);
  } catch (_) { throw new Error('保存文件失败'); }
  finally {
    await closeFile(file);
  }
}
