import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { RemoteHost, Session, HostStatus, Turn, EventInfo, Approval, Entry, TerminalChunk } from './RemoteHost';

@Entry
@Component
struct Index {
  @State origin: string = '';
  @State token: string = '';
  @State pin: string = '';
  @State error: string = '';
  @State connected: boolean = false;
  @State sessions: Session[] = [];
  @State agents: string[] = [];
  @State agent: string = '';
  @State title: string = '';
  @State selected: string = '';
  @State turns: Turn[] = [];
  @State draft: string = '';
  @State approvals: Approval[] = [];
  @State role: string = 'viewer';
  @State pairing: boolean = false;
  @State invite: string = '';
  @State code: string = '';
  @State name: string = '';
  @State fingerprint: string = '';
  @State hosts: string[] = [];
  @State path: string = '.';
  @State entries: Entry[] = [];
  @State file: string = '';
  @State content: string = '';
  @State report: string = '';
  @State tools: boolean = false;
  @State terminal: string = '';
  @State terminals: string[] = [];
  @State input: string = '';
  @State screen: string = '';
  @State filter: string = '';
  private paired: Map<string, string> = new Map<string, string>();
  private original: string = '';
  private client?: RemoteHost;
  private generation: number = 0;
  private cursor: number = 0;
  private request: string = util.generateRandomUUID(true).toLowerCase();

  async connect(): Promise<void> {
    const origin = this.origin;
    const version = ++this.generation;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const client = new RemoteHost(origin, this.token, context.filesDir, this.pin);
      if (this.pairing) {
        const key = await client.enroll(this.invite, this.code, this.name);
        if (version !== this.generation) return;
        this.paired.set(origin, key.token);
        this.hosts = Array.from(this.paired.keys());
        this.fingerprint = key.fingerprint;
        this.code = '';
        this.invite = '';
        this.pairing = false;
        this.error = '';
        return;
      }
      const status = await client.call<HostStatus>('status');
      const sessions = await client.call<Session[]>('sessions');
      if (version !== this.generation) return;
      this.client = client;
      this.sessions = sessions;
      this.agents = status.agents;
      this.agent = this.agents[0];
      this.role = status.role;
      this.connected = true;
      this.token = '';
      this.error = '';
      this.fingerprint = '';
    } catch (e) {
      if (version === this.generation) this.error = (e as Error).message;
    }
  }

  async create(): Promise<void> {
    const client = this.client;
    if (!client || this.title.trim().length === 0) return;
    try {
      const item = await client.call<Session>('create', { title: this.title, agent: this.agent });
      if (this.client !== client) return;
      this.sessions = [item].concat(this.sessions);
      this.title = '';
      this.open(item.id);
    } catch (e) { this.error = (e as Error).message; }
  }

  open(id: string): void {
    this.generation++;
    this.cursor = 0;
    this.selected = id;
    this.turns = [];
    this.approvals = [];
    this.draft = '';
    this.error = '';
    this.tools = false;
    this.file = '';
    this.content = '';
    this.original = '';
    this.path = '.';
    this.report = '';
    this.terminal = '';
    this.terminals = [];
    this.screen = '';
    this.input = '';
    this.entries = [];
    this.request = util.generateRandomUUID(true).toLowerCase();
    if (id.length > 0) this.poll(this.generation);
  }

  onPageHide(): void { this.generation++; }
  onPageShow(): void {
    if (this.selected.length > 0) this.poll(++this.generation);
  }

  async poll(version: number): Promise<void> {
    const client = this.client;
    if (!client || this.generation !== version) return;
    const session = this.selected;
    let delay = 100;
    try {
      const items = await client.call<Turn[]>('history', { session: session });
      const approvals = await client.call<Approval[]>('approvals', { session: session });
      if (this.generation !== version) return;
      this.turns = items;
      this.approvals = approvals;
      const events = await client.call<EventInfo[]>('events', {
        session: session, after: this.cursor, wait_ms: 5000
      });
      if (this.generation !== version) return;
      if (events.length > 0) this.cursor = events[events.length - 1].seq;
      for (const event of events) {
        if (event.kind !== 'TerminalOutput' || this.terminal.length === 0) continue;
        const chunk = JSON.parse(event.text) as TerminalChunk;
        if (chunk.id === this.terminal) {
          const bytes = new util.Base64Helper().decodeSync(chunk.base64);
          this.screen = (this.screen + util.TextDecoder.create('utf-8').decodeToString(bytes)).slice(-32000);
        }
      }
    } catch (e) {
      if (version === this.generation) this.error = (e as Error).message;
      delay = 3000;
    }
    if (this.generation === version) setTimeout(() => { this.poll(version); }, delay);
  }

  async act(method: string, values: Record<string, string | boolean>): Promise<void> {
    const client = this.client;
    if (!client) return;
    try {
      await client.call<Object>(method, values);
      if (this.client !== client) return;
      if (method === 'submit' && values['id'] === this.request) this.draft = '';
      this.error = '';
    } catch (e) { this.error = (e as Error).message; }
  }

  async workspace(op: string, value: string = ''): Promise<void> {
    const client = this.client;
    const sid = this.selected;
    const version = this.generation;
    if (!client || !sid.length) return;
    this.error = '';
    try {
      if (op === 'list') {
        const entries = await client.workspace<Entry[]>(sid,op,{ path:value });
        if (this.generation !== version) return;
        this.path = value;
        this.entries = entries;
        this.file = '';
      } else if (op === 'read') {
        const body = await client.workspace<string>(sid,op,{ path:value });
        if (this.generation !== version) return;
        this.file = value;
        this.original = body;
        this.content = body;
      } else if (op === 'write') {
        await client.workspace<Object>(sid,op,{ path:this.file, expected:this.original, content:this.content });
        if (this.generation === version) this.tools = false;
      } else if (op === 'terminals') {
        const list = await client.workspace<string[]>(sid,op);
        if (this.generation === version) this.terminals = list;
      } else if (op === 'open_terminal' || op === 'attach') {
        let id = value;
        if (op === 'open_terminal') id = await client.workspace<string>(sid,op,{ rows:24, cols:80 });
        if (this.generation !== version) return;
        this.terminal = id;
        this.screen = '';
        this.cursor = 0;
        this.poll(++this.generation);
      } else if (op === 'input') {
        await client.workspace<Object>(sid,op,{ id:this.terminal, data:value });
        if (this.generation === version && value === this.input + '\r') this.input = '';
      } else if (op === 'close_terminal') {
        await client.workspace<Object>(sid,op,{ id:this.terminal });
        if (this.generation !== version) return;
        this.terminal = '';
        this.workspace('terminals');
      } else {
        const args:Record<string,string | boolean | number> = {};
        if (op === 'git_diff') args['staged'] = value === 'staged';
        const text = await client.workspace<string>(sid,op,args);
        if (this.generation === version) this.report = text.length ? text : '无变更';
      }
    } catch (e) { if (this.generation === version) this.error = (e as Error).message; }
  }

  @Builder
  connection() {
    Row({ space: 6 }) {
      Button('令牌登录').layoutWeight(1).fontColor(this.pairing ? '#576D8A' : '#305EE9')
        .backgroundColor(this.pairing ? '#E4EBF7' : '#FFFFFF')
        .onClick(() => { this.pairing = false; this.code = ''; this.error = ''; })
      Button('邀请配对').layoutWeight(1).fontColor(this.pairing ? '#305EE9' : '#576D8A')
        .backgroundColor(this.pairing ? '#FFFFFF' : '#E4EBF7')
        .onClick(() => { this.pairing = true; this.token = ''; this.pin = ''; this.error = ''; })
    }.padding(5).borderRadius(26).backgroundColor('#E4EBF7').width('100%')
    TextInput({ placeholder: 'HTTPS 主机地址', text: this.origin }).onChange((v: string) => {
      this.origin = v;
      this.token = '';
      this.pin = '';
    })
    if (this.pairing) {
      TextInput({ placeholder: '邀请 ID', text: this.invite }).onChange((v: string) => { this.invite = v; })
      TextInput({ placeholder: '六位配对码', text: this.code }).type(InputType.Password)
        .onChange((v: string) => { this.code = v; })
      TextInput({ placeholder: '设备名称', text: this.name }).onChange((v: string) => { this.name = v; })
    } else {
      TextInput({ placeholder: '访问令牌', text: this.token }).type(InputType.Password)
        .onChange((v: string) => { this.token = v; })
      TextInput({ placeholder: '中继服务器公钥指纹', text: this.pin }).onChange((v: string) => { this.pin = v; })
    }
    Button(this.pairing ? '申请配对' : '连接').width('100%').backgroundColor('#305EE9').onClick(() => { this.connect(); })
    Text(this.pairing ? '请在桌面生成邀请，提交后核对指纹。' : '直接连接 HTTPS 主机时可留空中继指纹。')
      .fontColor('#576D8A').fontSize(14)
    if (this.fingerprint.length > 0) {
      Text('请在桌面核对设备指纹并授权')
      Text(this.fingerprint).copyOption(CopyOptions.LocalDevice)
    }
    if (this.hosts.length > 0) { Text('已配对主机仅在本次应用运行期间保留').fontSize(13) }
    ForEach(this.hosts, (host: string) => {
      Button(host).onClick(() => {
        this.origin = host;
        this.token = this.paired.get(host) ?? '';
        this.pin = '';
        this.pairing = false;
        this.connect();
      })
    })
  }

  @Builder
  project() {
    Button('返回对话').onClick(() => { this.tools = false; })
    Row({ space: 8 }) {
      Button('状态').onClick(() => { this.workspace('git_status'); })
      Button('分支').onClick(() => { this.workspace('git_branches'); })
      Button('差异').onClick(() => { this.workspace('git_diff'); })
    }
    Row({ space: 8 }) {
      Button('暂存区').onClick(() => { this.workspace('git_diff','staged'); })
      Button('历史').onClick(() => { this.workspace('git_log'); })
      Button('工作树').onClick(() => { this.workspace('worktrees'); })
    }
    if (this.report.length > 0) { Text(this.report).fontFamily('monospace').copyOption(CopyOptions.LocalDevice) }
    if (this.role === 'admin' || this.role === 'maintainer') {
      Row({space:8}) {
        Button('终端列表').onClick(() => { this.workspace('terminals'); })
        Button('新建终端').onClick(() => { this.workspace('open_terminal'); })
      }
      ForEach(this.terminals,(id:string) => {
        Button(id.slice(0,8)).onClick(() => { this.workspace('attach',id); })
      })
      if (this.terminal.length > 0) {
        Text(this.screen).fontFamily('monospace').fontColor(Color.White).backgroundColor('#182A46').padding(12)
        TextInput({text:this.input,placeholder:'终端输入'}).onChange((v:string) => {this.input=v;})
        Row({space:8}) {
          Button('发送').onClick(() => {this.workspace('input',this.input+'\r');})
          Button('Ctrl+C').onClick(() => {this.workspace('input','\u0003');})
          Button('关闭').onClick(() => {this.workspace('close_terminal');})
        }
      }
    }
    Text(this.path).fontSize(18).fontWeight(FontWeight.Bold)
    Button('根目录').onClick(() => { this.workspace('list','.'); })
    if (this.file.length > 0) {
      Text(this.file)
      TextArea({ text:this.content }).height(240).onChange((v:string) => { this.content = v; })
      if (this.role !== 'viewer') { Button('提交修改审批').onClick(() => { this.workspace('write'); }) }
    } else {
      ForEach(this.entries, (item: Entry) => {
        Button(item.name + (item.directory ? '/' : '')).onClick(() => {
          const path = this.path === '.' ? item.name : this.path + '/' + item.name;
          this.workspace(item.directory ? 'list' : 'read',path);
        })
      }, (item: Entry) => item.name)
    }
  }

  @Builder
  conversation() {
    Row({space:8}) {
      Button('会话列表').onClick(() => { this.open(''); })
      Button('工作区').onClick(() => { this.tools = true; this.workspace('list',this.path); })
    }
    ForEach(this.approvals, (item: Approval) => {
      if (item.state === 'pending' && item.details.length > 0) {
        Column({space:10}) {
          Text('待审批  ·  ' + item.kind).fontWeight(FontWeight.Bold)
          Text(item.details).copyOption(CopyOptions.LocalDevice)
          Row({space:8}) {
            Button('拒绝').onClick(() => { this.act('decide',{id:item.id, allow:false}); })
            Button('批准一次').onClick(() => { this.act('decide',{id:item.id, allow:true}); })
          }
        }.padding(16).backgroundColor('#FFF3E1').borderRadius(14)
      }
    }, (item: Approval) => item.id + item.state)
    ForEach(this.turns, (turn: Turn) => {
      Column({space:8}) {
        Text(turn.prompt).fontWeight(FontWeight.Bold)
        Text(turn.state).fontSize(12).fontColor('#305EE9')
        Text(turn.output).copyOption(CopyOptions.LocalDevice)
        if (turn.error) { Text(turn.error).fontColor(Color.Red) }
        if (this.role !== 'viewer' && (turn.state === 'queued' || turn.state === 'running')) {
          Button('停止').onClick(() => { this.act('cancel', { id: turn.id }); })
        }
        if (turn.approval && turn.approval_details) {
          Text(turn.approval_details)
          Button('拒绝').onClick(() => { this.act('decide', { id: turn.approval!, allow: false }); })
          Button('批准一次').onClick(() => { this.act('decide', { id: turn.approval!, allow: true }); })
        }
      }.padding(15).width('100%').backgroundColor('#FFFFFF').borderRadius(14).alignItems(HorizontalAlign.Start)
    }, (turn:Turn) => turn.id + turn.state + turn.output.length.toString() + (turn.approval ?? ''))
    if (this.role !== 'viewer') {
      TextInput({ placeholder: '输入任务', text: this.draft }).onChange((v: string) => {
        this.draft = v;
        this.request = util.generateRandomUUID(true).toLowerCase();
      })
      Button('发送').enabled(this.draft.trim().length > 0).onClick(() => {
        this.act('submit', { session: this.selected, prompt: this.draft, id: this.request });
      })
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 14 }) {
          Image($r('app.media.aster_mark')).width(54).height(54)
          Column({ space: 3 }) {
            Text('Aster').fontSize(26).fontWeight(FontWeight.Bold).fontColor('#182A46')
            Text(this.connected ? this.origin : '连接远程工作区').fontSize(14).fontColor('#576D8A').maxLines(1)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        }.width('100%')
        if (this.error.length > 0) { Text(this.error).fontColor(Color.Red) }
        if (!this.connected) {
          this.connection()
        } else if (this.selected.length === 0) {
          Button('断开').onClick(() => {
            this.open('');
            this.client = undefined;
            this.connected = false;
            this.sessions = [];
          })
          if (this.role !== 'viewer') {
            ForEach(this.agents, (name:string) => {
              Row() {
                Radio({value:name,group:'agent'}).checked(this.agent === name)
                  .onChange((checked:boolean) => { if(checked) this.agent = name; })
                Text(name)
              }
            })
            TextInput({placeholder:'会话标题',text:this.title}).onChange((v:string) => { this.title=v; })
            Button('新建会话').onClick(() => { this.create(); })
          }
          TextInput({placeholder:'搜索会话',text:this.filter}).onChange((v:string) => {this.filter=v;})
          ForEach(this.sessions, (item:Session) => {
            if (!item.archived && item.title.includes(this.filter)) {
              Button(item.title).width('100%').onClick(() => { this.open(item.id); })
            }
          }, (item:Session) => item.id + this.filter)
        } else if (this.tools) {
          this.project()
        } else {
          this.conversation()
        }
      }.width('100%').padding(20)
    }.height('100%').backgroundColor('#F5F8FD')
  }
}
