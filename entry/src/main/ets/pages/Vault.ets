import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

// One device identity per exact HTTPS origin. Metadata listings never request secret bytes.
export class Vault {
  private static key(origin: string): Uint8Array {
    const encoded = util.TextEncoder.create('utf-8').encodeInto('aster:' + origin);
    if (encoded.length > 256) throw new Error('地址过长，无法作为设备标识');
    return encoded;
  }

  static async save(origin: string, token: string): Promise<void> {
    const values: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    values.set(asset.Tag.ALIAS, Vault.key(origin));
    values.set(asset.Tag.SECRET, util.TextEncoder.create('utf-8').encodeInto(token));
    values.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
    values.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    try { await asset.add(values); }
    catch (_) { throw new Error('无法将凭据保存到设备保险箱'); }
  }

  static async load(origin: string): Promise<string> {
    const params: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    params.set(asset.Tag.ALIAS, Vault.key(origin));
    params.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results = await asset.query(params);
      const bytes = results[0].get(asset.Tag.SECRET) as Uint8Array;
      return util.TextDecoder.create('utf-8').decodeToString(bytes);
    } catch (_) { throw new Error('无法读取设备凭据'); }
  }

  static async list(): Promise<string[]> {
    const params: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    params.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES);
    const hosts: string[] = [];
    try {
      const rows = await asset.query(params);
      for (const item of rows) {
        const raw = item.get(asset.Tag.ALIAS) as Uint8Array;
        const name = util.TextDecoder.create('utf-8').decodeToString(raw);
        if (name.startsWith('aster:https://')) hosts.push(name.slice(6));
      }
    } catch (e) {
      if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('无法读取已配对设备');
    }
    return hosts;
  }

  static async forget(origin: string): Promise<void> {
    const params: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    params.set(asset.Tag.ALIAS, Vault.key(origin));
    try { await asset.remove(params); }
    catch (e) {
      if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('无法移除设备凭据');
    }
  }
}
