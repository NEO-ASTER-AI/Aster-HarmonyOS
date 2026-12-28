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

export interface HostStatus { agents: string[]; role: string; }
export interface Approval { id:string; kind:string; state:string; details:string; }
export interface Entry { name:string; directory:boolean; }
export interface Credential { token:string; fingerprint:string; }
export interface TerminalChunk { id:string; base64:string; }
interface Operation {
  method:string;
  session:string;
  action:Record<string, string | number | boolean>;
}
export interface EventInfo { seq: number; kind:string; text:string; }
interface Result<T> { data: T; }

export class RemoteHost {
  private origin: string;
  private token: string;
  private files: string;
  private pin: string;
  constructor(origin: string, token: string, files: string, pin: string) {
    this.origin = origin;
    this.token = token;
    this.files = files;
    this.pin = pin;
    if (!/^https:\/\/[a-zA-Z0-9.-]+(:[0-9]+)?$/.test(origin)) {
      throw new Error('Enter an HTTPS origin');
    }
  }

  async call<T>(method: string, args: Record<string, string | number | boolean> = {}): Promise<T> {
    args['method'] = method;
    return this.post<T>(JSON.stringify(args), false);
  }

  async workspace<T>(session:string, op:string, args: Record<string, string | number | boolean> = {}):Promise<T> {
    args['op'] = op;
    const body:Operation={ method:'workspace', session:session, action:args };
    return this.post<T>(JSON.stringify(body),false);
  }

  async enroll(id:string, code:string, name:string):Promise<Credential> {
    if(!/^[0-9]{6}$/.test(code) || !/^[0-9a-f-]{36}$/.test(id) || !name.trim().length) {
      throw new Error('请检查配对信息');
    }
    const body:Record<string,string>={id:id,code:code,name:name};
    return this.post<Credential>(JSON.stringify(body),true);
  }

  private async post<T>(body:string, pairing:boolean):Promise<T> {
    const request = http.createHttp();
    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    if (!pairing) headers['Authorization']='Bearer ' + this.token;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: headers,
      extraData: body,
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
      const response = await request.request(this.origin + (pairing ? '/v1/pair' : '/v1/call'), options);
      if (response.responseCode !== 200) {
        throw new Error('HTTP ' + response.responseCode);
      }
      return (JSON.parse(response.result as string) as Result<T>).data;
    } finally {
      request.destroy();
    }
  }
}
