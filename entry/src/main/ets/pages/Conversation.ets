import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { RemoteHost, HostStatus, Session, EventInfo, Turn, SteeringReceipt, Approval, Note, NoteRef, Download, FileInput, AttachmentInfo, sessionAccess } from './RemoteHost';
import { pickFile, saveFile, stage, Staged } from './Materials';
import { NoteLibrary } from './NoteLibrary';
import { ProjectTools } from './ProjectTools';
import { AgentQuestion, PendingQuestion, ReplyField, pendingQuestion, initialReplies } from './RemoteHost';
import { turnState } from './RemoteHost';
import { ProgressPanel } from './ProgressPanel';
import { QuestionPanel, receiptLabel } from './QuestionPanel';
import { StatusBadge, receiptName, scopeName, requiresReview } from './Style';

interface Difference { path: string; operation: string; before: string | null; after: string | null; }

@Component
export struct Conversation {
  client?: RemoteHost;
  session?: Session;
  info?: HostStatus;
  onExit?: () => void;
  @Prop @Watch('restart') active: boolean;
  @Link panel: string;
  @State error: string = '';
  @State offline: boolean = false;
  @State loading: boolean = true;
  @State turns: Turn[] = [];
  @State expanded: string[] = [];
  @State question?: PendingQuestion = undefined;
  @State replies: ReplyField[] = [];
  @State answering: boolean = false;
  @State approvals: Approval[] = [];
  @State draft: string = '';
  @State notes: Note[] = [];
  @State files: Staged[] = [];
  @State sending: boolean = false;
  @State editing: string = '';
  @State revised: string = '';
  @State count: number = 30;
  private generation: number = 0;
  private request: string = util.generateRandomUUID(true).toLowerCase();
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void { this.restart(); }
  aboutToDisappear(): void { this.generation++; }
  restart(): void {
    const epoch = ++this.generation;
    if (this.active) this.refresh(epoch, -1, true);
  }
  invalidate(): void { this.request = util.generateRandomUUID(true).toLowerCase(); }
  async refresh(epoch: number, after: number, dirty: boolean): Promise<void> {
    if (epoch !== this.generation || !this.active || !this.client) return;
    const sid = this.session!.id;
    let next = after;
    try {
      if (after < 0) next = (await this.client.call<HostStatus>('status')).cursor;
      if (dirty) {
        const replies = await this.client.call<Turn[]>('history', {'session':sid});
        const approvals = await this.client.call<Approval[]>('approvals', {'session':sid});
        if (epoch !== this.generation) return;
        const follow = this.loading || (this.panel === 'thread' && this.scroller.isAtEnd());
        this.turns = replies;
        const pending = pendingQuestion(replies, sid);
        if (pending?.item.id !== this.question?.item.id) {
          if (this.panel === 'answer') this.panel = 'thread';
          this.question = pending;
          this.replies = pending ? initialReplies(pending.item) : [];
          this.answering = false;
          this.error = '';
        }
        this.approvals = approvals.filter((item: Approval) => item.state === 'pending');
        this.loading = false;
        this.offline = false;
        if (this.panel === 'thread' && (follow || this.approvals.length > 0)) {
          setTimeout(() => {
            if (epoch === this.generation && this.panel === 'thread') {
              this.scroller.scrollEdge(this.approvals.length > 0 ? Edge.Top : Edge.Bottom);
            }
          }, 30);
        }
      }
      if (epoch !== this.generation) return;
      const events = await this.client.call<EventInfo[]>('events',{'session':sid,'after':next,'wait_ms':7000});
      if (epoch !== this.generation) return;
      if (events.length > 0) next = events[events.length-1].seq;
      const changed = events.some((item:EventInfo) => !item.kind.startsWith('Terminal'));
      setTimeout(() => { this.refresh(epoch,next,changed); }, 100);
    } catch (_) {
      if (epoch !== this.generation) return;
      this.offline = true;
      setTimeout(() => { this.refresh(epoch,-1,true); }, 2500);
    }
  }

  async sendReply(action: string): Promise<void> {
    const request = this.question;
    if (!request || this.answering || this.offline) return;
    this.answering = true;
    try {
      await this.client!.answerQuestion(request, action, this.replies);
      if (this.question?.item.id !== request.item.id) return;
      this.error = '';
      this.panel = 'thread';
      this.replies = [];
      this.question = undefined;
      this.restart();
    } catch (_) {
      if (this.question?.item.id === request.item.id) {
        this.error = '回答未确认，请检查问题状态、填写范围和连接';
        this.answering = false;
        this.restart();
      }
    }
  }

  async act(op: string,args: Record<string,string | boolean>): Promise<void> {
    try {
      await this.client!.call<Object>(op,args);
      this.editing = '';
      this.error = '';
    } catch (_) { this.error = '操作失败，请刷新并检查权限'; }
  }
  async addLocal(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const file = await pickFile(context,4194304);
      if (file) await this.include(file.name,file);
    } catch (_) { this.error = '未能打开附件，请选择 4 MiB 内的文件'; }
  }
  async include(name: string, blob: Download): Promise<void> {
    try {
      const file = await stage(name,blob,this.files);
      this.files = this.files.concat([file]);
      this.invalidate();
      this.panel = 'preview';
      this.error = '';
    } catch (e) { this.error = (e as Error).message; }
  }
  async save(task: string, index: number, file: AttachmentInfo): Promise<void> {
    try {
      const blob = await this.client!.call<Download>('attachment', {'session':this.session!.id,'task':task,'index':index});
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await saveFile(context,file.name,blob,file.sha256);
      this.error = '';
    } catch (_) { this.error = '未能保存文件，请检查完整性和写入权限'; }
  }
  running(): Turn | undefined {
    return this.turns.find((item: Turn) => item.state === 'running');
  }
  async send(task: string = ''): Promise<void> {
    if (this.sending || this.draft.trim().length === 0) return;
    if (task && (this.files.length || this.notes.length ||
        util.TextEncoder.create('utf-8').encodeInto(this.draft).length > 16384)) {
      this.error = '补充指令只接受 16 KiB 以内的文字';
      return;
    }
    const id = this.request;
    this.sending = true;
    try {
      const notes: NoteRef[] = [];
      for (const item of this.notes) {
        const ref: NoteRef = {id:item.id,revision:item.revision};
        notes.push(ref);
      }
      const files = this.files.map((item: Staged): FileInput => item.file);
      const sid = this.session!.id;
      if (task) await this.client!.steer(sid,task,id,this.draft);
      else if (files.length || notes.length) await this.client!.compose(sid,id,this.draft,files,notes);
      else await this.client!.call<Turn>('submit',{'session':sid,'id':id,'prompt':this.draft});
      if (this.request === id) {
        this.draft = ''; this.notes = []; this.files = []; this.invalidate();
      }
      this.error = '';
      this.restart();
    } catch (_) { this.error = task ? '未能确认送达，请检查本轮回执。草稿已保留。' : '未能发送，请核对连接、附件和记忆版本'; }
    finally { this.sending = false; }
  }
  difference(text:string): Difference | undefined {
    try {
      const detail = JSON.parse(text) as Difference;
      if (['create','edit','remove'].includes(detail.operation)) return detail;
    } catch (_) { return undefined; }
    return undefined;
  }

  @Builder
  review(id:string, details:string) {
    Column({space:10}) {
      Text('待审批').fontWeight(FontWeight.Bold).fontColor($r('app.color.warning'))
      if (this.difference(details)) {
        Text(this.difference(details)!.path).fontWeight(FontWeight.Medium)
        Text(this.difference(details)!.before ?? '（新建）').fontFamily('monospace')
          .fontColor($r('app.color.danger')).copyOption(CopyOptions.LocalDevice)
        Text(this.difference(details)!.after ?? '（删除）').fontFamily('monospace')
          .fontColor($r('app.color.success')).copyOption(CopyOptions.LocalDevice)
      } else {
        Text(details).fontSize(14).copyOption(CopyOptions.LocalDevice)
      }
      Row({space:8}) {
        Button('拒绝').layoutWeight(1).backgroundColor($r('app.color.field')).fontColor($r('app.color.danger'))
          .onClick(() => { this.act('decide',{'id':id,'allow':false}); })
        Button('批准一次').layoutWeight(1).backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
          .onClick(() => { this.act('decide',{'id':id,'allow':true}); })
      }.width('100%')
    }.padding(16).width('100%').backgroundColor($r('app.color.surface')).alignItems(HorizontalAlign.Start)
      .border({width:1,color:$r('app.color.warning'),radius:18})
  }

  @Builder
  turn(item: Turn) {
    Column({space:8}) {
      Text('你').fontSize(13).fontColor($r('app.color.tint')).fontWeight(FontWeight.Medium)
      Text(item.prompt).fontSize(16).copyOption(CopyOptions.LocalDevice)
      if (item.memories) { Text('已引用 ' + item.memories.length.toString() + ' 条记忆').fontSize(13) }
      if (item.files) {
        ForEach(item.files, (file:AttachmentInfo, n:number) => {
          Button('下载  ·  ' + file.name).fontColor($r('app.color.tint')).backgroundColor($r('app.color.surface'))
            .onClick(() => { this.save(item.id,n,file); })
        })
      }
    }.width('94%').alignSelf(ItemAlign.End).padding(15).backgroundColor($r('app.color.field')).borderRadius(18)
      .alignItems(HorizontalAlign.Start)
    if (item.steering) {
      ForEach(item.steering, (note:SteeringReceipt) => {
        Column({space:6}) {
          Text('本轮补充  ·  ' + receiptName(note.state)).fontSize(13).fontWeight(FontWeight.Medium)
            .fontColor(note.state === 'injected' ? $r('app.color.success') :
              (note.state === 'sending' || note.state === 'pending' ? $r('app.color.tint') : $r('app.color.warning')))
          Text(note.text).fontSize(16).copyOption(CopyOptions.LocalDevice)
        }.width('94%').alignSelf(ItemAlign.End).padding(15).backgroundColor($r('app.color.surface'))
          .borderRadius(18).alignItems(HorizontalAlign.Start)
      }, (note:SteeringReceipt) => note.id + note.state)
    }
    Column({space:10}) {
      Row({space:8}) {
        Image($r('app.media.aster_mark')).width(26).height(26).borderRadius(8)
        Text(this.session!.agent).fontWeight(FontWeight.Bold).layoutWeight(1)
        StatusBadge({state:turnState(item)})
      }.width('100%')
      if (item.progress && (item.progress.plan.length > 0 || item.progress.tools.length > 0)) {
        ProgressPanel({task:item.id, data:item.progress, expanded:$expanded})
      }
      if (item.questions) {
        ForEach(item.questions, (q:AgentQuestion) => {
          if (q.state !== 'pending') {
            Text(receiptLabel(q.state) + '  ·  ' + q.form.message).fontSize(14)
              .maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).fontColor($r('app.color.muted'))
          }
        }, (q:AgentQuestion) => q.id + q.state)
      }
      if (item.output.length) {
        Text(item.output.slice(0,32768)).fontSize(15).lineHeight(23).copyOption(CopyOptions.LocalDevice)
        if (item.output.length > 32768) { Text('长回复已折叠，原文保留在服务器。').fontSize(13) }
      }
      if (item.error) { Text(item.error).fontColor($r('app.color.danger')) }
      if (this.info!.role !== 'viewer' && (item.state === 'running' || item.state === 'queued')) {
        if (this.editing === item.id) {
          TextArea({text:this.revised}).onChange((value:string) => { this.revised = value; })
          Button('保存').onClick(() => { this.act('edit_queued',{'id':item.id,'prompt':this.revised}); })
        }
        Row({space:6}) {
          if (item.state === 'queued') {
            Button('编辑').onClick(() => { this.editing = item.id; this.revised = item.prompt; })
            Button('优先').onClick(() => { this.act('prioritize',{'id':item.id,'interrupt':false}); })
          }
          Button('停止').fontColor($r('app.color.danger')).backgroundColor($r('app.color.field'))
            .onClick(() => { this.act('cancel',{'id':item.id}); })
        }
      }
      if (item.approval && item.approval_details && requiresReview(this.info!.role) &&
        (item.decision === undefined || item.decision === null)) {
        this.review(item.approval,item.approval_details)
      }
    }.padding(16).backgroundColor($r('app.color.surface')).width('100%').borderRadius(18)
      .alignItems(HorizontalAlign.Start)
  }
  @Builder
  preview() {
    Scroll() {
      Column({space:12}) {
        Text('材料会随本次任务发给 Agent，请先移除敏感信息。').fontSize(14).fontColor($r('app.color.muted'))
        ForEach(this.files, (item:Staged) => {
          Column({space:6}) {
            Text(item.file.name).fontSize(16).fontWeight(FontWeight.Bold)
            Text(item.length.toString() + ' 字节  ·  SHA-256 ' + item.file.sha256.slice(0,12)).fontSize(13)
              .fontColor($r('app.color.muted'))
            if (item.picture) {
              Image((item.file.base64.startsWith('iVBOR') ? 'data:image/png;base64,' : 'data:image/jpeg;base64,') +
                item.file.base64).width('100%').height(190).objectFit(ImageFit.Contain)
            }
            Text(item.excerpt).fontSize(13).fontFamily('monospace').copyOption(CopyOptions.LocalDevice)
            Button('移除附件').fontColor($r('app.color.danger')).backgroundColor(Color.Transparent).onClick(() => {
              this.files = this.files.filter((f:Staged) => f.file.name !== item.file.name || f.file.sha256 !== item.file.sha256);
              this.invalidate();
            })
          }.padding(16).borderRadius(18).width('100%').backgroundColor($r('app.color.surface')).alignItems(HorizontalAlign.Start)
        }, (item:Staged) => item.file.name + item.file.sha256)
        ForEach(this.notes, (item:Note) => {
          Column({space:8}) {
            Text(item.title).fontWeight(FontWeight.Bold)
            Text(scopeName(item.scope) + '  ·  v' + item.revision.toString()).fontSize(13).fontColor($r('app.color.muted'))
            Text(item.text).copyOption(CopyOptions.LocalDevice)
            Button('取消引用').backgroundColor(Color.Transparent).fontColor($r('app.color.danger')).onClick(() => {
              this.notes = this.notes.filter((note:Note) => note.id !== item.id); this.invalidate();
            })
          }.padding(16).borderRadius(18).width('100%').backgroundColor($r('app.color.surface')).alignItems(HorizontalAlign.Start)
        })
      }.width('100%')
    }.layoutWeight(1).width('100%')
  }

  @Builder
  composer(current: Turn | undefined) {
    Column({space:8}) {
      if (current && current.steerable && !current.approval && !this.notes.length && !this.files.length) {
        Row() {
          Text('执行中').fontColor($r('app.color.success')).fontWeight(FontWeight.Medium).fontSize(14)
          Blank()
          Button('补充本轮').enabled(!this.sending && this.draft.trim().length > 0)
            .fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
            .onClick(() => { this.send(current.id); })
        }.width('100%')
      }
      if (this.notes.length + this.files.length > 0) {
        Button(this.files.length.toString() + ' 个文件  ·  ' + this.notes.length.toString() + ' 条记忆   预览')
          .fontSize(14).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.panel = 'preview'; })
      }
      TextArea({text:this.draft,placeholder:'输入任务…'}).constraintSize({minHeight:44,maxHeight:116})
        .backgroundColor($r('app.color.background')).fontSize(16).onChange((value:string) => {
          if (this.draft !== value) { this.draft = value; this.invalidate(); }
        })
      Row({space:6}) {
        Button('附件').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.addLocal(); })
        Button('记忆库').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.panel = 'notes'; })
        Blank()
        Button(this.sending ? '发送中' : (current ? '排队' : '发送')).enabled(!this.sending && this.draft.trim().length > 0)
          .fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent'))
          .onClick(() => { this.send(); })
      }.width('100%')
    }.padding(12).backgroundColor($r('app.color.surface')).borderRadius(18)
      .alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  timeline() {
    if (this.question && !this.session!.archived && this.info!.role !== 'viewer') {
      Row({space:8}) {
        Column({space:4}) {
          Text(this.question!.item.agent + '  ·  等待回答').fontSize(13).fontColor($r('app.color.warning'))
          Text(this.question!.item.form.message).fontWeight(FontWeight.Medium).maxLines(2)
            .textOverflow({overflow:TextOverflow.Ellipsis})
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button('查看问题').backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
          .onClick(() => { this.panel = 'answer'; })
      }.width('100%').padding(14).backgroundColor($r('app.color.surface')).borderRadius(18)
    }
    Scroll(this.scroller) {
      Column({space:12}) {
        if (this.loading) { LoadingProgress().height(36).width(36) }
        if (!this.loading && !this.turns.length && !this.approvals.length) {
          Text('开始新的任务').fontWeight(FontWeight.Bold).fontSize(22).margin({top:50})
          Text('描述目标，或引用文件和项目记忆。').fontColor($r('app.color.muted')).fontSize(14)
        }
        ForEach(this.approvals, (item: Approval) => {
          if (item.details.length && requiresReview(this.info!.role)) { this.review(item.id,item.details) }
          else { Text('等待有审批权限的设备处理').fontColor($r('app.color.warning')) }
        }, (item:Approval) => item.id + item.state)
        if (this.turns.length > this.count) {
          Button('更多历史').onClick(() => { this.count += 30; })
        }
        ForEach(this.turns.slice(-this.count), (item:Turn) => { this.turn(item) },
          (item:Turn) => item.id + item.state + item.output.length.toString() + item.prompt + (item.approval ?? '') +
            (item.decision === undefined || item.decision === null ? 'n' : item.decision ? '1' : '0') +
            (item.questions ?? []).map((q: AgentQuestion) => q.id + q.state).join(',') +
            JSON.stringify(item.progress ?? null) + JSON.stringify(item.steering ?? []) + (item.steerable ? '1' : '0'))
      }.width('100%')
    }.layoutWeight(1).width('100%')
    if (!this.session!.archived && this.info!.role !== 'viewer') { this.composer(this.running()) }
  }
  title(): string {
    if (this.panel === 'answer') return '回答问题';
    if (this.panel === 'notes') return '记忆库';
    if (this.panel === 'tools') return '工作区';
    if (this.panel === 'preview') return '任务上下文';
    return this.session!.title;
  }
  build() {
    Column({space:12}) {
      Row({space:10}) {
        Button(this.panel === 'thread' ? '‹' : this.panel === 'answer' ? '返回对话' : '完成').accessibilityText('返回')
          .fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { if (this.panel === 'thread') this.onExit?.(); else this.panel = 'thread'; })
        Text(this.title()).fontWeight(FontWeight.Bold).fontSize(18).layoutWeight(1)
          .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
        if (this.panel === 'thread') {
          Button('工作区').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
            .onClick(() => { this.panel = 'tools'; })
        }
      }.width('100%')
      if (this.error.length) { Text(this.error).fontColor($r('app.color.danger')) }
      if (this.offline) { Text('连接中断，正在重试…').fontColor($r('app.color.warning')) }
      if (this.panel === 'preview') { this.preview() }
      else if (this.panel === 'answer' && this.question) {
        QuestionPanel({item:this.question!.item, rows:$replies, disabled:this.answering || this.offline,
          onSubmit:(action:string) => { this.sendReply(action); }}).layoutWeight(1)
      }
      else if (this.panel === 'notes') {
        NoteLibrary({client:this.client!,sid:this.session!.id,role:this.info!.role,selected:$notes,
          onChanged:() => { this.invalidate(); }}).layoutWeight(1)
      } else if (this.panel === 'tools') {
        ProjectTools({client:this.client!,sid:this.session!.id,role:this.info!.role,active:this.active,
          access:sessionAccess(this.info,this.session!),onSubmitted:() => { this.panel = 'thread'; this.restart(); },
          onInclude:(name:string,blob:Download) => { this.include(name,blob); }}).layoutWeight(1)
      } else { this.timeline() }
    }.width('100%').height('100%').constraintSize({maxWidth:740}).padding(14)
  }
}
