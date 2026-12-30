export interface Invitation {
  id: string; code: string; origin: string;
}

export function parseInvitation(link: string, fallback: string, id: string, code: string): Invitation {
  let origin = fallback.trim();
  let pairId = id.trim();
  let secret = code.trim();
  const uri = link.trim();
  if (uri.length > 0) {
    const prefix = 'aster://pair?';
    if (!uri.startsWith(prefix) || uri.indexOf('#') >= 0 || uri.length > 2048) throw new Error('邀请格式不正确');
    const values: Record<string, string> = {};
    for (const field of uri.substring(prefix.length).split('&')) {
      const equals = field.indexOf('=');
      if (equals <= 0) throw new Error('邀请缺少字段');
      const key = field.slice(0, equals);
      if (!['id', 'code', 'host'].includes(key) || values[key] !== undefined) throw new Error('邀请字段无效');
      values[key] = decodeURIComponent(field.slice(equals + 1));
    }
    origin = values['host'] ?? origin;
    pairId = values['id'] ?? '';
    secret = values['code'] ?? '';
  }
  if (!/^https:\/\/[a-zA-Z0-9.-]+(:[0-9]+)?$/.test(origin) ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(pairId) ||
      !/^[0-9]{6}$/.test(secret)) throw new Error('请核对 HTTPS 地址、邀请 ID 和六位配对码');
  return { origin: origin, id: pairId, code: secret };
}
