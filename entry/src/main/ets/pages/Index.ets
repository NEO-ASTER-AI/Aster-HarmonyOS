import { common } from '@kit.AbilityKit';
import { RemoteHost, Session, HostStatus } from './RemoteHost';
import { Invitation, parseInvitation } from './Pairing';
import { Vault } from './Vault';
import { Header } from './Style';
import { Board } from './Board';
import { Conversation } from './Conversation';

@Entry
@Component
struct Index {
  @StorageLink('asterInvitation') incoming: string = '';
  @State origin: string = '';
  @State token: string = '';
  @State pin: string = '';
  @State error: string = '';
  @State hosts: string[] = [];
  @State pairing: boolean = false;
  @State manual: boolean = false;
  @State relay: boolean = false;
  @State link: string = '';
  @State invite: string = '';
  @State code: string = '';
  @State name: string = '';
  @State fingerprint: string = '';
  @State busy: boolean = false;
  @State connected: boolean = false;
  @State selected: string = '';
  @State active: boolean = true;
  @State panel: string = 'thread';
  @State trail: string[] = [];
  private session?: Session;
  private client?: RemoteHost;
  private status?: HostStatus;
  private version: number = 0;

  aboutToAppear(): void { this.saved(); this.receiveInvitation(); }
  onPageHide(): void { this.active = false; }
  onPageShow(): void { this.active = true; this.receiveInvitation(); }
  receiveInvitation(): void {
    if (!this.incoming.length) return;
    const link = this.incoming;
    this.incoming = '';
    if (this.busy) { this.error = '请等待当前操作完成后重新扫码'; return; }
    try {
      const invite = parseInvitation(link, this.origin, '', '');
      if (this.connected) this.disconnect();
      this.pairing = true;
      this.manual = false;
      this.link = link;
      this.origin = invite.origin;
      this.error = '';
    } catch (_) {
      if (!this.connected) { this.pairing = true; this.error = '扫码邀请无效，请检查链接'; }
    }
  }
  onBackPress(): boolean {
    if (this.panel !== 'thread') { this.panel = 'thread'; return true; }
    if (this.selected.length > 0) { this.selected = ''; return true; }
    if (this.trail.length > 0) { this.trail = this.trail.slice(0, -1); return true; }
    if (this.connected) { this.disconnect(); return true; }
    return false;
  }
  async saved(): Promise<void> {
    try { this.hosts = await Vault.list(); }
    catch (_) { this.error = '无法读取设备凭据，请确认设备已解锁'; }
  }
  async forget(origin: string): Promise<void> {
    try { await Vault.forget(origin); await this.saved(); }
    catch (_) { this.error = '无法移除本地凭据'; }
  }
  disconnect(): void {
    this.version++;
    this.client = undefined;
    this.status = undefined;
    this.session = undefined;
    this.selected = '';
    this.panel = 'thread';
    this.trail = [];
    this.token = '';
    this.pin = '';
    this.error = '';
    this.connected = false;
    this.saved();
  }
  switchMode(value: boolean): void {
    if (this.busy || this.pairing === value) return;
    this.token = '';
    this.pin = '';
    this.code = '';
    this.invite = '';
    this.link = '';
    this.error = '';
    this.pairing = value;
  }
  async confirmPair(): Promise<void> {
    try {
      const invite = parseInvitation(this.manual ? '' : this.link, this.origin, this.invite, this.code);
      if (!this.name.trim().length) throw new Error('请填写设备名称');
      const answer = await this.getUIContext().getPromptAction().showDialog({
        title: '确认配对主机', message: invite.origin,
        buttons: [{ text: '取消',color: '#78859D' }, { text: '提交申请', color: '#5169DD' }]
      });
      if (answer.index === 1) await this.enroll(invite);
    } catch (e) { this.error = (e as Error).message; }
  }
  async enroll(invite: Invitation): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      const client = new RemoteHost(invite.origin, '', '', '');
      const result = await client.enroll(invite.id, invite.code, this.name.trim());
      this.fingerprint = result.fingerprint;
      this.link = '';
      this.invite = '';
      this.code = '';
      this.origin = invite.origin;
      this.pairing = false;
      this.error = '';
      await Vault.save(invite.origin, result.token);
      await this.saved();
    } catch (_) { this.error = '配对或保存失败。请检查邀请、设备解锁状态与网络。'; }
    finally { this.busy = false; }
  }
  async connect(saved: string = ''): Promise<void> {
    if (this.busy) return;
    const version = ++this.version;
    const origin = saved.length > 0 ? saved : this.origin.trim();
    const pin = saved.length > 0 || !this.relay ? '' : this.pin.trim();
    this.busy = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const key = saved.length > 0 ? await Vault.load(saved) : this.token.trim();
      if (!key.length || (this.relay && !saved.length && !pin.length)) throw new Error('请填写连接凭据');
      const client = new RemoteHost(origin, key, context.filesDir, pin);
      const status = await client.call<HostStatus>('status');
      if (this.version !== version) return;
      this.status = status;
      this.client = client;
      this.origin = origin;
      this.token = '';
      this.error = '';
      this.fingerprint = '';
      this.connected = true;
    } catch (e) {
      if (this.version === version) {
        this.error = (e as Error).message === 'HTTP 401' ? '设备尚未获准或凭据已失效' : '请核对 HTTPS 地址、凭据和网络';
      }
    } finally { this.busy = false; }
  }

  @Builder
  tab(label: string, paired: boolean) {
    Button(label).layoutWeight(1).height(42).type(ButtonType.Normal).borderRadius(12)
      .fontColor(paired === this.pairing ? $r('app.color.tint') : $r('app.color.muted'))
      .backgroundColor(paired === this.pairing ? $r('app.color.surface') : Color.Transparent)
      .onClick(() => { this.switchMode(paired); })
  }

  @Builder
  login() {
    Scroll() {
      Column({ space: 16 }) {
        Header()
        Row() {
          this.tab('令牌登录', false)
          this.tab('邀请配对', true)
        }.width('100%').padding(4).backgroundColor($r('app.color.line')).borderRadius(16)
        if (this.error.length) { Text(this.error).fontColor($r('app.color.danger')).fontSize(14) }
        Column({space: 12}) {
          Text(this.pairing ? '设备配对' : '工作区地址').fontSize(19).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.body'))
          Text(this.pairing ? '核对主机后提交，并在桌面批准此设备。' : '填写服务器或中继的 HTTPS 地址。')
            .fontColor($r('app.color.muted')).fontSize(14)
          TextInput({ placeholder: this.pairing ? 'HTTPS 地址（邀请未包含时填写）' : 'https://', text: this.origin })
            .onChange((value: string) => { this.origin = value; this.token = ''; this.pin = ''; this.error = ''; })
          if (this.pairing) {
            if (this.manual) {
              TextInput({placeholder:'邀请 ID', text:this.invite}).onChange((value: string) => { this.invite = value; })
              TextInput({placeholder:'六位配对码', text:this.code}).type(InputType.Password).maxLength(6)
                .onChange((value: string) => { this.code = value; })
            } else {
              TextInput({placeholder:'粘贴 aster://pair 邀请', text:this.link}).type(InputType.Password)
                .onChange((value: string) => { this.link = value; })
            }
            TextInput({placeholder:'设备名称', text:this.name}).onChange((value: string) => { this.name = value; })
            Button(this.manual ? '使用邀请链接' : '手动输入配对码').backgroundColor(Color.Transparent)
              .fontColor($r('app.color.tint')).onClick(() => {
                this.manual = !this.manual; this.link = ''; this.invite = ''; this.code = '';
              })
          } else {
            TextInput({placeholder:'访问令牌', text:this.token}).type(InputType.Password)
              .onChange((value: string) => { this.token = value; })
            if (this.relay) {
              TextInput({placeholder:'中继服务器公钥指纹', text:this.pin}).onChange((value: string) => { this.pin = value; })
              Text('使用已导入应用目录的 CA 与设备证书。').fontSize(13).fontColor($r('app.color.muted'))
            }
          }
          Button(this.busy ? '连接中…' : this.pairing ? '申请配对' : '连接工作区')
            .type(ButtonType.Normal).borderRadius(14).width('100%').height(48)
            .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
            .onClick(() => { if (this.pairing) this.confirmPair(); else this.connect(); })
        }.padding(18).width('100%').backgroundColor($r('app.color.surface')).borderRadius(20)
          .alignItems(HorizontalAlign.Start).enabled(!this.busy)
        if (!this.pairing) {
          Button(this.relay ? '收起证书中继' : '证书中继  ＋').backgroundColor($r('app.color.field'))
            .fontColor($r('app.color.tint')).width('100%').onClick(() => { this.relay = !this.relay; this.pin = ''; })
          if (this.fingerprint.length) {
            Text('请在桌面核对指纹并授权').fontColor($r('app.color.warning')).fontWeight(FontWeight.Medium)
            Text(this.fingerprint).fontFamily('monospace').fontSize(13).copyOption(CopyOptions.LocalDevice)
          }
          ForEach(this.hosts, (host: string) => {
            Row({space: 8}) {
              Button(host).layoutWeight(1).backgroundColor($r('app.color.surface')).fontColor($r('app.color.tint'))
                .onClick(() => { this.connect(host); })
              Button('移除').fontColor($r('app.color.danger')).backgroundColor(Color.Transparent)
                .onClick(() => { this.getUIContext().getPromptAction().showDialog({
                  title:'移除本地配对？', message:host + ' 的主机端授权需单独撤销。',
                  buttons:[{text:'取消',color:'#78859D'},{text:'移除',color:'#BE3555'}]
                }).then((choice) => { if (choice.index === 1) this.forget(host); }); })
            }.width('100%')
          }, (host: string) => host)
        }
        Text('任务在远程服务器执行。关闭应用后可重新连接并查看进度。')
          .fontColor($r('app.color.muted')).fontSize(13).textAlign(TextAlign.Center)
      }.padding(18).width('100%').constraintSize({maxWidth: 720})
    }.height('100%').width('100%')
  }

  build() {
    Column() {
      if (!this.connected) {
        this.login()
      } else if (!this.selected.length) {
        Board({client: this.client!, trail: $trail, origin: this.origin, active: this.active, onExit: () => { this.disconnect(); },
          onOpen: (session: Session, status: HostStatus) => {
            this.session = session; this.status = status; this.selected = session.id;
          }})
      } else {
        Conversation({client: this.client!, session: this.session!, info: this.status!, active: this.active,
          panel: $panel, onExit: () => { this.selected = ''; this.panel = 'thread'; }})
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.background'))
  }
}
