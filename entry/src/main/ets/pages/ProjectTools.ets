import { common } from '@kit.AbilityKit';
import { Approval, Capabilities, Download, Entry, FileMatch, Matches, RemoteHost } from './RemoteHost';
import { pickFile, saveFile } from './Materials';
import { StatusBadge } from './Style';
import { TerminalView } from './TerminalView';

interface Command { op:string; name:string; }
const VIEWS: Command[] = [
  {op:'git_status',name:'状态'}, {op:'git_diff',name:'未暂存'}, {op:'staged',name:'已暂存'},
  {op:'git_branches',name:'分支'}, {op:'git_log',name:'历史'}, {op:'worktrees',name:'工作树'}
];
const CHANGES: Command[] = [
  {op:'stage',name:'暂存文件'}, {op:'unstage',name:'取消暂存'}, {op:'commit',name:'提交暂存区'},
  {op:'create_branch',name:'创建分支'}, {op:'switch_branch',name:'切换分支'},
  {op:'add_worktree',name:'创建工作树'}, {op:'remove_worktree',name:'移除工作树'}
];

@Component
export struct ProjectTools {
  client?: RemoteHost;
  @Prop sid: string;
  @Prop role: string;
  @Prop active: boolean;
  access?: Capabilities;
  onSubmitted?: () => void;
  onInclude?: (name:string,blob:Download) => void;
  @State page: string = 'menu';
  @State error: string = '';
  @State busy: boolean = false;
  @State directory: string = '.';
  @State entries: Entry[] = [];
  @State query: string = '';
  @State matches: FileMatch[] = [];
  @State limited: boolean = false;
  @State searching: boolean = false;
  @State full: string = '';
  @State name: string = '';
  @State content: string = '';
  @State original: string = '';
  @State readable: boolean = false;
  @State gitView: string = '';
  @State gitLines: string[] = [];
  @State gitOp: string = '';
  @State gitArg: string = '';
  @State history: Approval[] = [];
  private visible: boolean = false;

  aboutToAppear(): void { this.visible = true; }
  aboutToDisappear(): void { this.visible = false; }

  child(name: string): string { return this.directory === '.' ? name : this.directory + '/' + name; }

  async run(task: () => Promise<void>): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.error = '';
    try {
      await task();
    } catch (cause) {
      const message = (cause as Error).message;
      this.error = message === 'HTTP 409' ? '文件或状态已变化，请重新打开后再试。' :
        message === 'HTTP 403' ? '当前设备或 Agent 无此权限。' : '操作失败，请检查内容、网络和主机权限。';
    } finally { this.busy = false; }
  }

  async files(path:string): Promise<void> {
    await this.run(async () => {
      const entries = await this.client!.workspace<Entry[]>(this.sid,'list',{'path':path});
      this.entries = entries;
      this.directory = path;
      this.page = 'files';
      this.query = '';
      this.searching = false;
    });
  }

  async find(): Promise<void> {
    const query = this.query.trim();
    if (!query.length) { this.searching = false; return; }
    await this.run(async () => {
      const result = await this.client!.workspace<Matches>(this.sid,'find',{'path':this.directory,'query':query});
      this.matches = result.items;
      this.limited = result.truncated;
      this.searching = true;
    });
  }

  async preview(path:string): Promise<void> {
    await this.run(async () => {
      this.original = '';
      this.readable = false;
      try {
        this.original = await this.client!.workspace<string>(this.sid,'read',{'path':path});
        this.readable = true;
      } catch (_) { this.error = '未能读取文本，可尝试下载。'; }
      this.full = path;
      this.name = path.substring(path.lastIndexOf('/')+1);
      this.page = 'file';
    });
  }

  async transfer(include: boolean): Promise<void> {
    await this.run(async () => {
      const data = await this.client!.workspace<Download>(this.sid,'download',{'path':this.full});
      if (!this.visible) return;
      if (include) this.onInclude?.(this.name,data);
      else await saveFile(this.getUIContext().getHostContext() as common.UIAbilityContext,this.name,data);
    });
  }

  async change(op: string): Promise<void> {
    await this.run(async () => {
      const input = this.name.trim();
      if (op === 'create_file') {
        if (!input.length || input === '.' || input === '..' || /[\/\\:\x00-\x1f]/.test(input)) {
          this.error = '请填写有效的文件名';
          return;
        }
        await this.client!.workspace<Approval>(this.sid,op,{'path':this.child(input),'content':this.content});
      } else if (op === 'write') {
        await this.client!.workspace<Approval>(this.sid,op,
          {'path':this.full,'expected':this.original,'content':this.content});
      } else if (op === 'upload') {
        const file = await pickFile(this.getUIContext().getHostContext() as common.UIAbilityContext,1048576);
        if (!file || !this.visible) return;
        const path = this.child(file.name);
        if (!await this.confirm('提交上传审批？',path)) return;
        await this.client!.workspace<Approval>(this.sid,op,{'path':path,'base64':file.base64,'sha256':file.sha256});
      } else if (op === 'remove_file') {
        if (!await this.confirm('申请删除此文件？',this.full)) return;
        await this.client!.workspace<Approval>(this.sid,op,{'path':this.full,'expected':this.original});
      } else { throw new Error('未知文件操作'); }
      if (this.visible) this.onSubmitted?.();
    });
  }

  async confirm(title: string, message: string): Promise<boolean> {
    try {
      const result = await this.getUIContext().getPromptAction().showDialog({
        title:title, message:message,
        buttons:[{text:'取消',color:'#78859D'},{text:'提交审批',color:'#5169DD'}]
      });
      return result.index === 1 && this.visible;
    } catch (_) { return false; }
  }

  async git(op:string): Promise<void> {
    await this.run(async () => {
      const text = op === 'git_diff' || op === 'staged' ?
        await this.client!.workspace<string>(this.sid,'git_diff',{'staged':op === 'staged'}) :
        await this.client!.workspace<string>(this.sid,op);
      this.gitLines = text.slice(0,98304).split('\n');
      if (text.length > 98304) this.gitLines.push('预览已截断');
      if (!text.trim().length) this.gitLines = ['无变更'];
      this.gitView = op;
      this.page = 'git';
    });
  }

  async requestGit(op:string,arg:string): Promise<void> {
    if (!arg.trim().length) { this.error = '请输入操作参数'; return; }
    await this.run(async () => {
      await this.client!.gitChange(this.sid,op,arg);
      if (this.visible) this.onSubmitted?.();
    });
  }

  async approvals(): Promise<void> {
    await this.run(async () => {
      this.history = await this.client!.call<Approval[]>('approvals',{'session':this.sid});
      this.page = 'history';
    });
  }

  goBack(): void {
    this.error = '';
    if (this.page === 'edit') this.page = 'file';
    else if (this.page === 'file' || this.page === 'new') this.page = 'files';
    else if (this.page === 'files' && this.searching) { this.searching = false; this.query = ''; }
    else if (this.page === 'files' && this.directory !== '.') {
      const index = this.directory.lastIndexOf('/');
      this.files(index > 0 ? this.directory.substring(0,index) : '.');
    } else if (this.page === 'change') this.page = 'git';
    else this.page = 'menu';
  }

  @Builder
  option(title: string, desc: string, action: () => void) {
    Row({space:10}) {
      Column({space:6}) {
        Text(title).fontWeight(FontWeight.Bold).fontSize(17)
        Text(desc).fontColor($r('app.color.muted')).fontSize(14)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text('›').fontSize(25).fontColor($r('app.color.tint'))
    }.padding(18).borderRadius(18).width('100%').backgroundColor($r('app.color.surface'))
      .onClick(action)
  }

  @Builder
  menu() {
    Scroll() {
      Column({space:12}) {
        if (this.access?.files) {
          this.option('文件','浏览、搜索与下载',() => { this.files('.'); })
        }
        if (this.access?.git) {
          this.option('Git 与工作树','分支、差异和提交历史',() => { this.git('git_status'); })
        }
        if (this.access?.terminal) {
          this.option('终端','连接远端交互式 Shell',() => { this.page = 'terminal'; })
        }
        this.option('审批记录','查看申请内容和处理结果',() => { this.approvals(); })
      }.width('100%')
    }.width('100%').layoutWeight(1).align(Alignment.TopStart)
  }

  @Builder
  browser() {
    Text(this.directory === '.' ? '项目根目录' : this.directory).fontWeight(FontWeight.Medium).width('100%')
    Row({space:8}) {
      TextInput({placeholder:'搜索文件名或内容',text:this.query}).layoutWeight(1).enterKeyType(EnterKeyType.Search)
        .onChange((text:string) => {this.query = text;}).onSubmit(() => { this.find(); })
      Button('搜索').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
        .onClick(() => { this.find(); })
    }
    if (this.searching) {
      Text(this.matches.length.toString()+' 项结果'+(this.limited ? '  ·  已截断，请缩小范围' : ''))
        .fontSize(14).fontColor($r('app.color.muted'))
      List({space:8}) {
        ForEach(this.matches,(hit:FileMatch) => {
          ListItem() {
            this.option(hit.path+(hit.line ? '  ·  '+hit.line.toString() : ''),hit.preview,() => {this.preview(hit.path);})
          }
        },(hit:FileMatch,i:number) => i.toString()+'|'+hit.path+'|'+hit.preview)
      }.width('100%').layoutWeight(1)
    } else {
      if (this.entries.length === 0) { Text('空目录').fontColor($r('app.color.muted')) }
      List({space:6}) {
        ForEach(this.entries,(item:Entry) => {
          ListItem() {
            Row({space:8}) {
              Text(item.directory ? '/' : '·').fontWeight(FontWeight.Bold).fontColor($r('app.color.tint'))
              Text(item.name).fontSize(16).layoutWeight(1)
              Text('›').fontColor($r('app.color.muted'))
            }.width('100%').padding(14).borderRadius(14).backgroundColor($r('app.color.surface'))
              .onClick(() => {
                const path = this.child(item.name);
                if (item.directory) this.files(path);
                else this.preview(path);
              })
          }
        },(item:Entry) => this.child(item.name)+'|'+item.directory.toString())
      }.width('100%').layoutWeight(1)
      if (this.access?.write_files) {
        Row({space:8}) {
          Button('新建文件').layoutWeight(1).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
            .onClick(() => { this.name = ''; this.content = ''; this.page = 'new'; })
          Button('上传文件').layoutWeight(1).backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
            .onClick(() => { this.change('upload'); })
        }
      }
    }
  }

  @Builder
  file() {
    Text(this.full).fontWeight(FontWeight.Medium).width('100%')
    Scroll() {
      Text(this.original.slice(0,65536)+(this.original.length>65536 ? '\n… 预览已截断' :
        this.original.length === 0 && this.readable ? '空文件' : ''))
        .copyOption(CopyOptions.LocalDevice).fontFamily('monospace').fontSize(14)
    }.backgroundColor($r('app.color.surface')).padding(14).borderRadius(16).align(Alignment.TopStart)
      .width('100%').layoutWeight(1)
    Row({space:8}) {
      Button('下载').layoutWeight(1).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
        .onClick(() => { this.transfer(false); })
      if (this.role !== 'viewer') {
        Button('引用到对话').layoutWeight(1).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.transfer(true); })
      }
    }
    if (this.access?.git_write) {
      Row({space:8}) {
        Button('暂存').layoutWeight(1).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.requestGit('stage',this.full.replace(/^\.\//,'')); })
        Button('取消暂存').layoutWeight(1).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.requestGit('unstage',this.full.replace(/^\.\//,'')); })
      }
    }
    if (this.access?.write_files && this.readable) {
      Row({space:8}) {
        Button('申请删除').layoutWeight(1).fontColor($r('app.color.danger')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.change('remove_file'); })
        Button('编辑文件').layoutWeight(1).backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
          .onClick(() => { this.content = this.original; this.page = 'edit'; })
      }
    }
  }

  @Builder
  editor() {
    if (this.page === 'new') {
      TextInput({text:this.name,placeholder:'文件名'}).onChange((text:string) => {this.name = text;})
    } else { Text(this.full).fontWeight(FontWeight.Medium).width('100%') }
    TextArea({placeholder:'正文',text:this.content}).layoutWeight(1).fontFamily('monospace')
      .backgroundColor($r('app.color.surface')).fontSize(15).onChange((text:string) => {this.content = text;})
    Button('提交修改审批').width('100%').height(48).backgroundColor($r('app.color.accent'))
      .fontColor($r('app.color.on_accent'))
      .enabled(this.page === 'new' ? this.name.trim().length > 0 : this.content !== this.original)
      .onClick(() => { this.change(this.page === 'new' ? 'create_file' : 'write'); })
  }

  lineColor(text:string): Resource {
    if (text.startsWith('+')) return $r('app.color.success');
    if (text.startsWith('-')) return $r('app.color.danger');
    if (text.startsWith('@@')) return $r('app.color.tint');
    return $r('app.color.body');
  }

  @Builder
  repository() {
    Scroll() {
      Row({space:6}) {
        ForEach(VIEWS,(item:Command) => {
          Button(item.name).fontSize(15)
            .fontColor(this.gitView === item.op ? $r('app.color.on_accent') : $r('app.color.tint'))
            .backgroundColor(this.gitView === item.op ? $r('app.color.accent') : $r('app.color.field'))
            .onClick(() => { this.git(item.op); })
        },(item:Command) => item.op)
      }
    }.scrollable(ScrollDirection.Horizontal).width('100%').scrollBar(BarState.Off)
    List() {
      ForEach(this.gitLines,(line:string) => {
        ListItem() {
          Text(line || ' ').fontFamily('monospace').fontSize(14).lineHeight(20)
            .fontColor(this.lineColor(line)).copyOption(CopyOptions.LocalDevice)
        }
      },(line:string,n:number) => n.toString()+line)
    }.layoutWeight(1).width('100%').padding(12).backgroundColor($r('app.color.surface')).borderRadius(16)
    if (this.access?.git_write) {
      Button('申请变更').width('100%').height(48).backgroundColor($r('app.color.accent'))
        .fontColor($r('app.color.on_accent')).onClick(() => {
          this.gitOp = 'stage'; this.gitArg = ''; this.page = 'change';
        })
    }
  }

  @Builder
  gitForm() {
    Scroll() {
      Column({space:8}) {
        ForEach(CHANGES,(item:Command) => {
          if (!item.op.endsWith('_worktree') || this.access?.worktrees) {
            Button(item.name).width('100%')
              .fontColor(this.gitOp === item.op ? $r('app.color.on_accent') : $r('app.color.tint'))
              .backgroundColor(this.gitOp === item.op ? $r('app.color.accent') : $r('app.color.field'))
              .onClick(() => { this.gitOp = item.op; this.gitArg = ''; })
          }
        },(item:Command) => item.op)
      }.width('100%')
    }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    TextInput({text:this.gitArg,placeholder:this.gitOp.endsWith('stage') ? '相对文件路径' :
      this.gitOp === 'commit' ? '提交说明' : '分支名'}).onChange((text:string) => { this.gitArg = text; })
    Button('提交审批').width('100%').backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
      .enabled(this.gitArg.trim().length>0).onClick(() => { this.requestGit(this.gitOp,this.gitArg); })
  }

  @Builder
  log() {
    if (this.history.length === 0) { Text('尚无审批记录').fontColor($r('app.color.muted')) }
    List({space:12}) {
      ForEach(this.history,(approval:Approval) => {
        ListItem() {
          Column({space:8}) {
            Row() {
              Text(approval.kind).fontWeight(FontWeight.Bold).layoutWeight(1)
              StatusBadge({state:approval.state})
            }
            Text(approval.details).fontSize(14).fontFamily('monospace').copyOption(CopyOptions.LocalDevice)
          }.padding(16).borderRadius(18).width('100%').backgroundColor($r('app.color.surface'))
            .alignItems(HorizontalAlign.Start)
        }
      },(approval:Approval) => approval.id+approval.state)
    }.width('100%').layoutWeight(1)
  }

  build() {
    Column({space:12}) {
      if (this.page !== 'menu') {
        Row({space:8}) {
          Button('‹  返回').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
            .onClick(() => { this.goBack(); })
          Blank()
          if (this.busy) { LoadingProgress().width(24).height(24).color($r('app.color.tint')) }
        }.width('100%')
      }
      if (this.error.length > 0) { Text(this.error).fontSize(14).fontColor($r('app.color.danger')) }
      if (this.page === 'files') { this.browser() }
      else if (this.page === 'file') { this.file() }
      else if (this.page === 'edit' || this.page === 'new') { this.editor() }
      else if (this.page === 'git') { this.repository() }
      else if (this.page === 'change') { this.gitForm() }
      else if (this.page === 'history') { this.log() }
      else if (this.page === 'terminal') {
        TerminalView({client:this.client!,sid:this.sid,active:this.active}).layoutWeight(1)
      } else { this.menu() }
    }.width('100%').height('100%').enabled(!this.busy)
  }
}
