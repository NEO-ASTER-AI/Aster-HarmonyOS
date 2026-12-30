import { RemoteHost, EventInfo, Screen, TerminalNotice } from './RemoteHost';

interface Key { name: string; value: string; }
interface Size { cols: number; rows: number; }

const KEYS: Key[] = [
  { name:'Ctrl+C', value:'\u0003' }, { name:'Tab', value:'\t' }, { name:'Esc', value:'\u001b' },
  { name:'↑', value:'\u001b[A' }, { name:'↓', value:'\u001b[B' }, { name:'←', value:'\u001b[D' },
  { name:'→', value:'\u001b[C' }, { name:'⌫', value:'\u007f' }, { name:'Ctrl+D', value:'\u0004' },
  { name:'Ctrl+L', value:'\u000c' }
];
const SIZES: Size[] = [
  {cols:40,rows:18}, {cols:64,rows:20}, {cols:80,rows:24}, {cols:100,rows:32}, {cols:120,rows:42}
];

@Component
export struct TerminalView {
  client?: RemoteHost;
  @Prop sid: string;
  @Prop @Watch('reload') active: boolean;
  @State terminals: string[] = [];
  @State selected: string = '';
  @State command: string = '';
  @State error: string = '';
  @State screen: string = '';
  @State details: string = '';
  @State busy: boolean = false;
  @State closed: boolean = false;
  @State sizing: boolean = false;
  @State viewportWidth: number = 0;
  private generation: number = 0;

  aboutToAppear(): void { this.reload(); }
  aboutToDisappear(): void { this.generation++; }

  reload(): void {
    const epoch = ++this.generation;
    if (!this.active) return;
    if (this.selected.length > 0) this.watchScreen(epoch,-1,true);
    else this.list(epoch);
  }
  async list(epoch: number): Promise<void> {
    try {
      const ids = await this.client!.workspace<string[]>(this.sid,'terminals');
      if (this.generation !== epoch) return;
      this.terminals = ids;
      this.error = '';
    } catch (_) { if (epoch === this.generation) this.error = '未能获取终端列表'; }
  }
  select(id: string): void {
    this.command = '';
    this.error = '';
    this.selected = id;
    this.details = '正在连接…';
    this.screen = '';
    this.viewportWidth = 0;
    this.sizing = false;
    this.closed = false;
    this.reload();
  }
  async watchScreen(epoch: number, cursor: number, dirty: boolean): Promise<void> {
    const id = this.selected;
    if (!id.length || this.closed || !this.active || this.generation !== epoch) return;
    try {
      if (dirty) {
        const snapshot = await this.client!.workspace<Screen>(this.sid,'terminal_screen',{'id':id});
        if (epoch !== this.generation) return;
        cursor = snapshot.after;
        this.screen = snapshot.lines.join('\n');
        this.viewportWidth = snapshot.cols * 8;
        this.details = snapshot.cols.toString() + ' × ' + snapshot.rows.toString();
        if (snapshot.cursor) {
          this.details += '   ·   行 ' + (snapshot.cursor[0]+1).toString() + ' 列 ' + (snapshot.cursor[1]+1).toString();
        }
      }
      const events = await this.client!.call<EventInfo[]>('events',{'session':this.sid,'after':cursor,'wait_ms':7000});
      if (epoch !== this.generation) return;
      let redraw = false;
      for (const event of events) {
        cursor = event.seq;
        if (!event.kind.startsWith('Terminal')) continue;
        const notice = JSON.parse(event.text) as TerminalNotice;
        if (notice.id !== id) continue;
        if (event.kind === 'TerminalClosed') {
          this.closed = true;
          this.details = '终端已退出';
          return;
        }
        redraw = true;
      }
      setTimeout(() => { this.watchScreen(epoch,cursor,redraw); },100);
    } catch (e) {
      if (epoch !== this.generation) return;
      if ((e as Error).message === 'HTTP 404') {
        this.details = '终端已退出';
        this.closed = true;
        return;
      }
      this.details = '连接中断，正在重试…';
      setTimeout(() => { this.watchScreen(epoch,-1,true); },2200);
    }
  }
  async open(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      const id = await this.client!.workspace<string>(this.sid,'open_terminal',{'rows':24,'cols':80});
      this.select(id);
    } catch (_) { this.error = '新建终端失败，请检查权限'; }
    finally { this.busy = false; }
  }
  async send(key: string = ''): Promise<void> {
    if (this.busy || this.closed || !this.selected.length) return;
    const id = this.selected;
    const command = this.command;
    this.busy = true;
    try {
      await this.client!.workspace<Object>(this.sid,'input',{'id':id,'data':key || command+'\r'});
      if (this.selected === id && key.length === 0 && this.command === command) this.command = '';
      this.error = '';
    } catch (_) { this.error = '发送结果未知，请先核对终端输出'; }
    finally { this.busy = false; }
  }
  async resize(size: Size): Promise<void> {
    if (this.busy || this.closed) return;
    this.busy = true;
    try {
      await this.client!.workspace<Object>(this.sid,'resize',{'id':this.selected,'rows':size.rows,'cols':size.cols});
      this.sizing = false;
      this.error = '';
      this.reload();
    } catch (_) { this.error = '未能更改终端尺寸'; }
    finally { this.busy = false; }
  }
  async close(): Promise<void> {
    if (this.busy || this.closed) return;
    const id = this.selected;
    this.busy = true;
    try {
      const answer = await this.getUIContext().getPromptAction().showDialog({
        title:'关闭远程终端？', message:'此终端中的进程可能停止。返回列表可让终端在主机上继续运行。',
        buttons:[{text:'取消',color:'#7986A1'},{text:'关闭终端',color:'#DC465A'}]
      });
      if (answer.index !== 1 || this.closed || id !== this.selected) return;
      await this.client!.workspace<Object>(this.sid,'close_terminal',{'id':id});
      this.select('');
    } catch (_) { this.error = '关闭失败，请刷新列表'; }
    finally { this.busy = false; }
  }

  @Builder
  controls() {
    Scroll() {
      Row({space:8}) {
        ForEach(KEYS,(key: Key) => {
          Button(key.name).fontSize(15).height(40).constraintSize({minWidth:44})
            .backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
            .onClick(() => { this.send(key.value); })
        },(key: Key) => key.name)
      }
    }.scrollable(ScrollDirection.Horizontal).width('100%').scrollBar(BarState.Off).enabled(!this.busy)
    Row({space:8}) {
      TextInput({text:this.command,placeholder:'终端输入'}).layoutWeight(1).fontFamily('monospace')
        .enableAutoFill(false).enterKeyType(EnterKeyType.Send)
        .onChange((text:string) => { this.command = text; }).onSubmit(() => { this.send(); })
      Button('发送').backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
        .enabled(!this.busy).onClick(() => { this.send(); })
    }
  }

  @Builder
  console() {
    Row({space:8}) {
      Button('列表').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
        .onClick(() => { this.select(''); })
      Text(this.selected.slice(0,8)).fontFamily('monospace').layoutWeight(1)
      if (!this.closed) {
        Button('尺寸').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.sizing = !this.sizing; })
        Button('关闭').fontColor($r('app.color.danger')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.close(); })
      }
    }.enabled(!this.busy)
    if (this.sizing && !this.closed) {
      Scroll() {
        Row({space:8}) {
          ForEach(SIZES,(size:Size) => {
            Button(size.cols.toString()+' × '+size.rows.toString()).fontSize(14)
              .fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
              .onClick(() => { this.resize(size); })
          },(size:Size) => size.cols.toString())
        }
      }.scrollable(ScrollDirection.Horizontal).width('100%').scrollBar(BarState.Off)
    }
    Text(this.details).fontColor($r('app.color.muted')).fontSize(14).width('100%')
    Scroll() {
      Scroll() {
        Text(this.screen).copyOption(CopyOptions.LocalDevice).fontFamily('monospace')
          .fontColor('#D6EAF9').fontSize(13).lineHeight(18).constraintSize({minWidth:this.viewportWidth})
      }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.TopStart)
    }.backgroundColor('#0C1627').borderRadius(18).padding(12).layoutWeight(1)
      .align(Alignment.TopStart).width('100%')
    if (!this.closed) { this.controls() }
  }

  build() {
    Column({space:10}) {
      if (this.error.length > 0) { Text(this.error).fontColor($r('app.color.danger')) }
      if (this.selected.length > 0) { this.console() }
      else {
        Row() {
          Text(this.terminals.length.toString()+' 个活动终端').fontSize(18).fontWeight(FontWeight.Bold).layoutWeight(1)
          Button('刷新').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
            .onClick(() => { this.reload(); })
        }
        List({space:10}) {
          ForEach(this.terminals,(id:string) => {
            ListItem() {
              Row({space:12}) {
                Text('>_').fontFamily('monospace').fontColor($r('app.color.tint')).fontSize(20)
                Text(id.slice(0,8)).layoutWeight(1).fontFamily('monospace')
                Text('连接  ›').fontColor($r('app.color.tint'))
              }.width('100%').padding(18).backgroundColor($r('app.color.surface')).borderRadius(16)
                .onClick(() => { this.select(id); })
            }
          },(id:string) => id)
        }.layoutWeight(1).width('100%').enabled(!this.busy)
        Text('终端在远程主机的项目目录中运行。').fontSize(14).fontColor($r('app.color.muted'))
        Button('新建终端').width('100%').height(48)
          .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
          .enabled(!this.busy).onClick(() => { this.open(); })
      }
    }.width('100%').height('100%')
  }
}
