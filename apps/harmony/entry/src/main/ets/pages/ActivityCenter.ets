import { RemoteHost, Notice, RunDetail, WorkflowStep, Revision, Annotation } from './RemoteHost';
import { StatusBadge } from './Style';

function category(kind: string): string {
  if (kind === 'PermissionRequested' || kind === 'AgentQuestion' || kind === 'WorkflowQuestion') return '待办';
  if (kind.endsWith('Failed') || kind === 'TaskInterrupted') return '异常';
  return '其他';
}
function noticeName(kind: string): string {
  const names: Record<string, string> = {
    'PermissionRequested': '请求审批', 'AgentQuestion': 'Agent 提问', 'WorkflowQuestion': '等待回答',
    'TaskCompleted': '任务完成', 'TaskInterrupted': '任务中断', 'TaskFailed': '执行失败',
    'FileWriteCompleted': '文件已更新', 'FileWriteFailed': '写入失败',
    'WorkflowFailed': '工作流失败', 'WorkflowCompleted': '工作流完成', 'ArtifactCommented': '产物有新评论'
  };
  return names[kind] ?? '会话动态';
}
function tone(kind: string): Resource {
  if (category(kind) === '待办') return $r('app.color.warning');
  if (category(kind) === '异常') return $r('app.color.danger');
  return kind === 'ArtifactCommented' ? $r('app.color.tint') : $r('app.color.success');
}

@Component
export struct ActivityCenter {
  client?: RemoteHost;
  @Prop notices: Notice[];
  @Link filter: string;
  changed?: () => void;
  show?: (notice: Notice) => void;
  @State busy: boolean = false;
  @State error: string = '';
  @State limit: number = 20;
  private alive: boolean = false;
  aboutToAppear(): void { this.alive = true; }
  aboutToDisappear(): void { this.alive = false; }
  visible(): Notice[] {
    return this.notices.filter((item: Notice) => this.filter === '全部' ||
      (this.filter === '未读' ? !item.seen : category(item.kind) === this.filter));
  }
  async mark(item: Notice, navigate: boolean = false, all: boolean = false): Promise<void> {
    if (this.busy) return;
    if (navigate && item.seen) { this.show?.(item); return; }
    this.busy = true;
    this.error = '';
    try {
      if (all) await this.client!.call<Object>('mark_read', {'through':item.seq});
      else await this.client!.call<Object>('set_notice', {'seq':item.seq, 'seen':!item.seen});
      if (!this.alive) return;
      this.changed?.();
      if (navigate) this.show?.(item);
    } catch (_) { this.error = '未能同步已读状态，请重试。'; }
    finally { this.busy = false; }
  }
  @Builder
  card(item: Notice) {
    Column({space:10}) {
      Row() {
        Text(noticeName(item.kind)).fontSize(14).fontColor(tone(item.kind)).layoutWeight(1)
        Text(new Date(item.created * 1000).toLocaleString()).fontSize(12).fontColor($r('app.color.muted'))
      }.width('100%')
      Text(item.title).fontWeight(item.seen ? FontWeight.Regular : FontWeight.Bold)
        .fontColor($r('app.color.body')).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
      Row({space:4}) {
        Text(item.seen ? '已读' : '●  未读').layoutWeight(1).fontSize(13)
          .fontColor(item.seen ? $r('app.color.muted') : $r('app.color.tint'))
        Button(item.seen ? '标为未读' : '标为已读').fontSize(13)
          .fontColor($r('app.color.tint')).backgroundColor(Color.Transparent).enabled(!this.busy)
          .onClick(() => { this.mark(item); })
        Button(item.kind === 'AgentQuestion' || item.kind === 'WorkflowQuestion' ? '查看提问' : item.kind === 'ArtifactCommented' ? '查看评论' : '查看')
          .fontSize(13).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field')).enabled(!this.busy)
          .onClick(() => { this.mark(item, true); })
      }.width('100%')
    }.padding(16).borderRadius(18).width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.surface'))
  }
  build() {
    Column({space:12}) {
      Row() {
        Text('最近 ' + this.notices.length.toString() + ' 条动态').fontSize(14).fontColor($r('app.color.muted')).layoutWeight(1)
        Button('全部已读').fontColor($r('app.color.tint')).backgroundColor(Color.Transparent)
          .enabled(!this.busy && this.notices.some((item: Notice) => !item.seen))
          .onClick(() => { if (this.notices.length > 0) this.mark(this.notices[0], false, true); })
      }.width('100%')
      Row({space:4}) {
        ForEach(['全部', '未读', '待办', '异常'], (name: string) => {
          Button(name).layoutWeight(1).fontSize(14).padding(0).type(ButtonType.Normal).borderRadius(13)
            .fontColor(this.filter === name ? $r('app.color.tint') : $r('app.color.muted'))
            .backgroundColor(this.filter === name ? $r('app.color.field') : Color.Transparent)
            .onClick(() => { this.filter = name; this.limit = 20; })
        })
      }.width('100%')
      if (this.error.length) { Text(this.error).fontColor($r('app.color.danger')) }
      if (this.visible().length === 0) {
        Text(this.filter === '未读' ? '都已读完' : '暂无通知').padding(32).fontColor($r('app.color.muted'))
      }
      ForEach(this.visible().slice(0,this.limit), (item: Notice) => { this.card(item) })
      if (this.visible().length > this.limit) {
        Button('显示更多').onClick(() => { this.limit += 20; })
      }
    }.width('100%')
  }
}

@Component
export struct ActivityDetail {
  client?: RemoteHost;
  @Prop role: string;
  @Prop mode: string;
  @Prop reference: string;
  @Prop version: number;
  @Prop @Watch('refresh') active: boolean;
  @Prop @Watch('refresh') signal: number;
  @State error: string = '';
  @State busy: boolean = false;
  @State details: RunDetail | undefined = undefined;
  @State document: Revision | undefined = undefined;
  @State answer: string = '';
  @State body: string = '';
  @State anchor: string = '';
  private sequence: number = 0;
  aboutToAppear(): void { this.refresh(); }
  aboutToDisappear(): void { this.sequence++; }
  async refresh(): Promise<void> {
    const epoch = ++this.sequence;
    if (!this.active) return;
    try {
      if (this.mode === '运行记录') {
        const result = await this.client!.operation<RunDetail>('workflow', 'inspect', {'run':this.reference});
        if (epoch !== this.sequence || result.run.id !== this.reference) return;
        if (this.details?.run.node !== result.run.node) this.answer = '';
        this.details = result;
      } else {
        const value = await this.client!.revision(this.reference, this.version);
        if (epoch !== this.sequence) return;
        this.document = value;
      }
      this.error = '';
    } catch (_) { if (epoch === this.sequence) this.error = '无法加载记录，请核对权限并刷新。'; }
  }
  async submit(op: string, comment?: Annotation): Promise<void> {
    if (this.busy || !this.active) return;
    this.busy = true;
    const node = this.details?.run.node;
    try {
      if (op === 'answer' && node && this.answer.trim().length > 0) {
        await this.client!.operation<Object>('workflow','answer',{'run':this.reference,'node':node,'text':this.answer.trim()});
        if (this.details?.run.node === node) this.answer = '';
      } else if (op === 'comment' && this.document) {
        await this.client!.operation<Object>('artifact','comment',{'id':this.reference,
          'version':this.document.artifact.version,'anchor':this.anchor,'body':this.body});
        this.body = '';
        this.anchor = '';
      } else if (op === 'resolve' && comment) {
        await this.client!.operation<Object>('artifact','resolve',{'comment':comment.id,'resolved':!comment.resolved});
      }
      await this.refresh();
    } catch (_) { this.error = '提交未确认，请先刷新并核对当前版本。'; }
    finally { this.busy = false; }
  }
  @Builder
  workflow(data: RunDetail) {
    Column({space:14}) {
      Row() {
        Text(data.run.name).layoutWeight(1).fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.body'))
        StatusBadge({state:data.run.paused ? 'paused_run' : data.run.state})
      }.width('100%')
      if (data.run.question) {
        Text(data.run.question).fontSize(16).fontColor($r('app.color.body'))
        if (!data.run.paused && this.role !== 'viewer') {
          TextArea({text:this.answer,placeholder:'输入回答'}).enabled(!this.busy).height(96)
            .onChange((value:string) => { this.answer = value; })
          Button('提交回答').width('100%').height(46).type(ButtonType.Normal).borderRadius(14)
            .enabled(!this.busy && this.answer.trim().length > 0)
            .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
            .onClick(() => { this.submit('answer'); })
        }
      }
      if (data.run.error) { Text(data.run.error).fontColor($r('app.color.danger')) }
      if (data.run.output.length) {
        Text(data.run.output).copyOption(CopyOptions.InApp).fontSize(15).fontColor($r('app.color.body'))
      }
    }.padding(16).width('100%').backgroundColor($r('app.color.surface')).borderRadius(18).alignItems(HorizontalAlign.Start)
    if (data.steps.length > 0) {
      Column({space:14}) {
        Text('执行轨迹').fontWeight(FontWeight.Bold).fontSize(18).fontColor($r('app.color.body'))
        ForEach(data.steps, (step: WorkflowStep, index: number) => {
          Row({space:10}) {
            Text((index + 1).toString()).fontColor($r('app.color.tint')).fontSize(14)
            Text(step.node).layoutWeight(1).fontColor($r('app.color.body'))
            StatusBadge({state:step.state})
          }.width('100%')
        })
      }.padding(16).width('100%').backgroundColor($r('app.color.surface')).borderRadius(18).alignItems(HorizontalAlign.Start)
    }
  }
  @Builder
  discussion(data: Revision) {
    Column({space:10}) {
      Text(data.artifact.title).fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.body'))
      Text('v' + data.artifact.version.toString() + '   ·   ' + data.artifact.format.toUpperCase())
        .fontSize(13).fontColor($r('app.color.tint'))
      Text(data.content.slice(0,32768)).copyOption(CopyOptions.InApp).fontSize(15).fontColor($r('app.color.body'))
      if (data.content.length > 32768) { Text('内容已折叠').fontColor($r('app.color.muted')) }
    }.padding(16).width('100%').backgroundColor($r('app.color.surface')).borderRadius(18).alignItems(HorizontalAlign.Start)
    ForEach(data.comments, (entry: Annotation) => {
      Column({space:8}) {
        Text(entry.author).fontColor($r('app.color.muted')).fontSize(13).maxLines(1)
        if (entry.anchor.length) { Text(entry.anchor).fontColor($r('app.color.tint')).fontSize(14) }
        Text(entry.body).fontColor($r('app.color.body'))
        if (this.role !== 'viewer') {
          Button(entry.resolved ? '重新打开' : '标为已解决').enabled(!this.busy)
            .fontColor($r('app.color.tint')).backgroundColor($r('app.color.field')).onClick(() => { this.submit('resolve',entry); })
        } else if (entry.resolved) { Text('已解决').fontColor($r('app.color.success')) }
      }.padding(16).width('100%').backgroundColor($r('app.color.surface')).borderRadius(18).alignItems(HorizontalAlign.Start)
    })
    if (this.role !== 'viewer') {
      Column({space:10}) {
        TextInput({text:this.anchor,placeholder:'引用位置（可选）'}).onChange((value:string) => { this.anchor = value; })
        TextArea({text:this.body,placeholder:'添加评论'}).height(84).onChange((value:string) => { this.body = value; })
        Button('评论 v' + data.artifact.version.toString()).enabled(!this.busy && this.body.trim().length > 0)
          .fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent')).width('100%')
          .onClick(() => { this.submit('comment'); })
      }.enabled(!this.busy).padding(16).borderRadius(18).width('100%').backgroundColor($r('app.color.surface'))
    }
  }
  build() {
    Column({space:14}) {
      if (this.error.length > 0) { Text(this.error).fontColor($r('app.color.danger')) }
      if (this.details) { this.workflow(this.details!) }
      else if (this.document) { this.discussion(this.document!) }
      else if (!this.error.length) { LoadingProgress().width(36).height(36) }
    }.width('100%')
  }
}
