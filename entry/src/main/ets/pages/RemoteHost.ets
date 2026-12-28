import { http } from '@kit.NetworkKit';

export interface Session {
  id: string;
  title: string;
  archived: boolean;
}

export interface Turn {
  id: string;
  prompt: string;
  output: string;
  state: string;
  error: string | null;
  approval: string | null;
  approval_details: string | null;
}

export interface HostStatus { agents: string[]; }
export interface EventInfo { seq: number; }
interface Result<T> { data: T; }

export class RemoteHost {
  constructor(private origin: string, private token: string, private files: string, private pin: string) {
    if (!/^https:\/\/[a-zA-Z0-9.-]+(:[0-9]+)?$/.test(origin)) {
      throw new Error('Enter an HTTPS origin');
    }
  }

  async call<T>(method: string, args: Record<string, string | number | boolean> = {}): Promise<T> {
    const request = http.createHttp();
    args['method'] = method;
    const headers: Record<string, string> = {
      'Authorization': 'Bearer ' + this.token,
      'Content-Type': 'application/json'
    };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: headers,
      extraData: JSON.stringify(args),
      expectDataType: http.HttpDataType.STRING,
      maxRedirects: 0,
      connectTimeout: 8000,
      readTimeout: 15000,
      usingCache: false
    };
    if (this.pin.length > 0) {
      options.caPath = this.files + '/inner.pem';
      options.clientCert = {
        certPath: this.files + '/device.pem', keyPath: this.files + '/device.key'
      };
      options.certificatePinning = { publicKeyHash: this.pin, hashAlgorithm: 'SHA-256' };
    }
    try {
      const response = await request.request(this.origin + '/v1/call', options);
      if (response.responseCode !== 200) {
        throw new Error('HTTP ' + response.responseCode);
      }
      return (JSON.parse(response.result as string) as Result<T>).data;
    } finally {
      request.destroy();
    }
  }
}
