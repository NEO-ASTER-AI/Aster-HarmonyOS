import { RemoteHost, BoardCard, HostProject, HostStatus, Session, Notice, EventInfo,
  projectAgents, workspaceAvailable } from './RemoteHost';
import { ActivityCenter, ActivityDetail } from './ActivityCenter';
import { AgentDirectory } from './AgentDirectory';
import { UsagePanel } from './UsagePanel';
import { roleName, StatusBadge } from './Style';

@Component
export struct Board {
  client?: RemoteHost;
  onOpen?: (session: Session, info: HostStatus) => void;
  onExit?: () => void;
  @Prop origin: string;
  @Prop @Watch('resume') active: boolean;
  @State info: HostStatus | undefined = undefined;
  @State cards: BoardCard[] = [];
  @State trash: Session[] = [];
  @State notices: Notice[] = [];
  @Link trail: string[];
  @State signal: number = 0;
  @State reference: string = '';
  @State version: number = 0;
  @State inboxFilter: string = '全部';
  @State limit: number = 25;
  @State filter: string = '';
  @State tab: string = '会话';
  @State projectFilter: string = '';
  @State formProject: string = '';
  @State mode: string = '';
  @State subject: string = '';
  @State agent: string = '';
  @State title: string = '';
  @State prompt: string = '';
  @State error: string = '';
  @State busy: boolean = false;
  private sequence: number = 0;

  aboutToAppear(): void {
    this.projectFilter = this.client?.projectFilter ?? '';
    this.refresh();
  }
  aboutToDisappear(): void { this.sequence++; }
  resume(): void { if (this.active) this.refresh(); else this.sequence++; }

  page(): string { return this.trail.length ? this.trail[this.trail.length - 1] : '工作区'; }
  enter(page: string, reference: string = '', version: number = 0): void {
    this.reference = reference;
    this.version = version;
    this.trail = this.trail.concat([page]);
  }
  show(item: Notice): void {
    if (item.reference && item.kind.startsWith('Workflow')) this.enter('运行记录',item.reference);
    else if (item.reference && item.kind === 'ArtifactCommented') this.enter('产物评论',item.reference,item.version ?? 0);
    else {
      const card = this.cards.find((candidate: BoardCard) => candidate.session.id === item.session);
      if (card && this.info) this.onOpen?.(card.session, this.info);
      else this.error = '会话已移除，请刷新查看最新通知。';
    }
  }
  async refresh(): Promise<void> {
    const epoch = ++this.sequence;
    if (this.active) await this.snapshot(epoch);
  }
  async snapshot(epoch: number): Promise<void> {
    if (this.sequence !== epoch || !this.active) return;
    try {
      // Read status before all snapshots. Poll from this exact boundary to
      // include writes made by other clients while the reads were in flight.
      const info = await this.client!.call<HostStatus>('status');
      const cards = await this.client!.call<BoardCard[]>('board');
      const trash = await this.client!.call<Session[]>('trash');
      const notices = await this.client!.call<Notice[]>('inbox');
      if (epoch !== this.sequence) return;
      this.cards = cards;
      this.trash = trash;
      this.notices = notices;
      this.info = info;
      if (this.projectFilter.length && !this.projects().some((p: HostProject) => p.id === this.projectFilter)) {
        this.filterProject('');
      }
      this.signal++;
      this.error = '';
      setTimeout(() => { this.listen(epoch,info.cursor); }, 180);
    } catch (_) { this.reconnect(epoch); }
  }
  async listen(epoch: number, cursor: number): Promise<void> {
    if (this.sequence !== epoch || !this.active) return;
    try {
      const batch = await this.client!.call<EventInfo[]>('events',{'after':cursor,'wait_ms':8000});
      if (this.sequence !== epoch) return;
      if (batch.some((ev: EventInfo) => !ev.kind.startsWith('Terminal') && ev.kind !== 'MessageDelta')) {
        this.snapshot(epoch);
      } else {
        const next = batch.length > 0 ? batch[batch.length - 1].seq : cursor;
        setTimeout(() => { this.listen(epoch,next); }, 100);
      }
    } catch (_) { this.reconnect(epoch); }
  }
  reconnect(epoch: number): void {
    if (this.sequence !== epoch) return;
    this.error = '同步失败，正在重新连接。';
    setTimeout(() => { this.snapshot(epoch); }, 3000);
  }

  edit(mode: string, session?: Session): void {
    this.mode = mode;
    this.subject = session?.id ?? '';
    this.formProject = session ? (session.project ?? '') : this.projectFilter;
    this.agent = session?.agent ?? projectAgents(this.info, this.formProject)[0] ?? '';
    this.title = session?.title ?? '';
    this.prompt = '';
    if (session && mode !== '重命名') this.title += ' · ' + mode;
  }

  async apply(): Promise<void> {
    if (!this.canSave()) return;
    this.busy = true;
    const epoch = this.sequence;
    const args: Record<string, string> = {'title': this.title.trim()};
    let method = 'create';
    if (this.subject.length > 0) args['session'] = this.subject;
    if (this.mode === '重命名') method = 'rename';
    else if (this.mode === '复制分支') method = 'fork';
    else {
      args['agent'] = this.agent;
      if (this.mode === '子代理' || this.mode === '任务交接' || this.mode === '侧聊') {
        args['kind'] = this.mode === '子代理' ? 'subagent' : this.mode === '侧聊' ? 'side' : 'handoff';
        method = 'branch';
        if (this.prompt.trim().length > 0) args['prompt'] = this.prompt.trim();
      } else if (this.formProject.length) {
        args['project'] = this.formProject;
      }
    }
    try {
      const session = await this.client!.call<Session>(method,args);
      if (epoch !== this.sequence) return;
      this.mode = '';
      this.onOpen?.(session, this.info!);
    } catch (_) { this.error = '无法保存会话，请核对标题、Agent 和权限。'; }
    finally { this.busy = false; }
  }

  projects(): HostProject[] { return this.info?.projects ?? []; }
  includes(session: Session): boolean {
    return !this.projectFilter.length || session.project === this.projectFilter;
  }
  filterProject(id: string): void {
    this.projectFilter = id;
    this.client!.projectFilter = id;
    this.limit = 25;
  }
  selectProject(id: string): void {
    this.formProject = id;
    const agents = projectAgents(this.info, id);
    if (!agents.includes(this.agent)) this.agent = agents[0] ?? '';
  }
  needsAgent(): boolean { return this.mode !== '重命名' && this.mode !== '复制分支'; }
  canSave(): boolean {
    return !this.busy && this.title.trim().length > 0 &&
      (this.mode !== '子代理' || this.prompt.trim().length > 0) &&
      (!this.needsAgent() || projectAgents(this.info, this.formProject).includes(this.agent));
  }
  cardScope(session: Session): string {
    if (!session.project) return session.agent;
    const title = this.projects().find((p: HostProject) => p.id === session.project)?.title ?? session.project;
    return title + '  ·  ' + session.agent;
  }

  async change(op: string, item: Session, flag: boolean = false): Promise<void> {
    if (this.busy) return;
    try {
      if (op === 'delete') {
        const result = await this.getUIContext().getPromptAction().showDialog({
          title: '移入回收站？', message: item.title,
          buttons: [{text:'取消',color:'#78859D'},{text:'移入',color:'#BF2849'}]
        });
        if (result.index !== 1) return;
      }
      this.busy = true;
      const args: Record<string, string | boolean> = {'session': item.id};
      if (op === 'archive') args['archived'] = flag;
      if (op === 'pin') args['pinned'] = flag;
      if (op === 'pause_queue') args['paused'] = flag;
      await this.client!.call<Object>(op,args);
      await this.refresh();
    } catch (_) { this.error = '操作未被接受，请检查待处理任务和权限。'; }
    finally { this.busy = false; }
  }

  count(kind: string): number {
    let total = 0;
    for (const item of this.cards) {
      if (!this.includes(item.session)) continue;
      if (kind === 'pending' && (item.pending > 0 || (item.questions ?? 0) > 0)) total++;
      if (!item.session.archived) {
        if (kind === 'active') total++;
        else if (kind === 'running' && item.state === 'running') total++;
      }
    }
    return total;
  }
  visible(): BoardCard[] {
    const query = this.filter.trim().toLowerCase();
    return this.cards.filter((c:BoardCard) =>
      this.includes(c.session) &&
      (this.tab === '待办' ? c.pending > 0 || (c.questions ?? 0) > 0 : c.session.archived === (this.tab === '归档')) &&
      (c.session.title + ' ' + c.session.agent + ' ' + c.preview).toLowerCase().includes(query));
  }
  unread(): number { return this.notices.filter((item: Notice) => !item.seen).length; }
  @Builder
  metric(label: string, value: number, tint: string) {
    Column({space: 4}) {
      Text(value.toString()).fontSize(25).fontWeight(FontWeight.Bold).fontColor(tint)
      Text(label).fontSize(13).fontColor('#CDDCF6')
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
  }
  @Builder
  overview() {
    Stack({alignContent:Alignment.TopEnd}) {
      Image($r('app.media.aster_orbit')).width(98).height(76).objectFit(ImageFit.Contain).accessibilityLevel('no')
      Column({space: 16}) {
        Column({space:5}) {
          Text(this.origin.replace('https://','')).fontSize(17).fontWeight(FontWeight.Bold)
            .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).fontColor(Color.White)
          if (this.info) {
            Text(projectAgents(this.info, this.projectFilter).length.toString() + ' 个 Agent   ·   ' + roleName(this.info.role))
              .fontSize(13).fontColor('#96EAD5')
          }
        }.width('100%').padding({right:76}).alignItems(HorizontalAlign.Start)
        if (this.info) {
          Row() {
            this.metric('活跃会话', this.count('active'), '#FFFFFF')
            this.metric('执行中', this.count('running'), '#96EAD5')
            this.metric('待办会话', this.count('pending'), '#FFD498')
          }.width('100%')
        } else { LoadingProgress().width(28).height(28) }
      }.padding(18).width('100%')
    }.width('100%').borderRadius(20).clip(true)
      .linearGradient({angle:130,colors:[['#0E1E38',0],['#233F6D',1]]})
    if (this.info) {
      Row({space:10}) {
        Button('收件箱' + (this.unread() > 0 ? '  ·  ' + this.unread().toString() : ''))
          .fontSize(15).layoutWeight(1).height(46).type(ButtonType.Normal).borderRadius(14)
          .fontColor($r('app.color.tint')).backgroundColor($r('app.color.field')).onClick(() => { this.enter('收件箱'); })
        Button('Agent').fontSize(15).layoutWeight(1).height(46).type(ButtonType.Normal).borderRadius(14)
          .accessibilityText('Agent 管理').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.enter('Agent 管理'); })
        Button('模型用量').fontSize(15).layoutWeight(1).height(46).type(ButtonType.Normal).borderRadius(14)
          .fontColor($r('app.color.tint')).backgroundColor($r('app.color.field')).onClick(() => { this.enter('模型用量'); })
      }.width('100%')
    }
  }

  @Builder
  projectOptions(selected: string, defaultTitle: string, choose: (id: string) => void) {
    Scroll() {
      Row({space: 8}) {
        Button(defaultTitle).fontSize(14)
          .backgroundColor(!selected.length ? $r('app.color.accent') : $r('app.color.field'))
          .fontColor(!selected.length ? $r('app.color.on_accent') : $r('app.color.tint'))
          .onClick(() => { choose(''); })
        ForEach(this.projects(), (p: HostProject) => {
          Button(p.title).fontSize(14)
            .backgroundColor(p.id === selected ? $r('app.color.accent') : $r('app.color.field'))
            .fontColor(p.id === selected ? $r('app.color.on_accent') : $r('app.color.tint'))
            .onClick(() => { choose(p.id); })
        }, (p: HostProject) => p.id)
      }
    }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
  }

  @Builder
  form() {
    Column({space:10}) {
      Text(this.mode).fontSize(18).fontWeight(FontWeight.Bold)
      TextInput({text:this.title,placeholder:'会话标题'}).onChange((value:string) => { this.title = value; })
      if (this.mode === '新建会话' && this.projects().length > 0) {
        this.projectOptions(this.formProject, 'Agent 默认目录', (id: string) => { this.selectProject(id); })
      }
      if (this.needsAgent()) {
        Scroll() {
          Row({space:8}) {
            ForEach(projectAgents(this.info, this.formProject), (name:string) => {
              Button(name).fontColor(this.agent === name ? $r('app.color.on_accent') : $r('app.color.tint'))
                .backgroundColor(this.agent === name ? $r('app.color.accent') : $r('app.color.field'))
                .onClick(() => { this.agent = name; })
            }, (name:string) => name)
          }
        }.scrollable(ScrollDirection.Horizontal)
      }
      if (this.mode === '子代理' || this.mode === '任务交接' || this.mode === '侧聊') {
        TextArea({text:this.prompt,placeholder:'交给 Agent 的任务'}).height(96)
          .onChange((value:string) => { this.prompt = value; })
        if (this.mode === '任务交接' || this.mode === '侧聊') {
          Text('会向目标 Agent 复制已完成的对话。').fontSize(13).fontColor($r('app.color.warning'))
        }
      }
      Row({space:10}) {
        Button('取消').layoutWeight(1).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.mode = ''; })
        Button('确定').layoutWeight(1).fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent'))
          .enabled(this.canSave())
          .onClick(() => { this.apply(); })
      }
    }.padding(16).width('100%').backgroundColor($r('app.color.surface')).borderRadius(20)
  }

  @Builder
  options(item: BoardCard) {
    Menu() {
      if (!item.session.archived) {
        MenuItem({content:item.pinned ? '取消置顶' : '置顶会话'})
          .onClick(() => { this.change('pin',item.session,!item.pinned); })
        MenuItem({content:'重命名'}).onClick(() => { this.edit('重命名',item.session); })
        if (workspaceAvailable(this.info!, item.session)) {
          ForEach(['复制分支','侧聊','子代理','任务交接'], (method:string) => {
            MenuItem({content:method}).onClick(() => { this.edit(method,item.session); })
          })
        }
        MenuItem({content:item.paused ? '恢复队列' : '暂停队列'})
          .onClick(() => { this.change('pause_queue',item.session,!item.paused); })
      }
      MenuItem({content:item.session.archived ? '恢复会话' : '归档会话'})
        .onClick(() => { this.change('archive',item.session,!item.session.archived); })
      if (item.session.archived) {
        MenuItem({content:'移入回收站'}).onClick(() => { this.change('delete',item.session); })
      }
    }
  }
  @Builder
  card(item: BoardCard) {
    Column({space:10}) {
      Row({space:8}) {
        Text(item.session.title).fontWeight(FontWeight.Bold).fontSize(18).layoutWeight(1)
          .fontColor($r('app.color.body')).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
        StatusBadge({state:item.pending > 0 ? 'pending' : (item.questions ?? 0) > 0 ? 'question' : item.paused ? 'paused' : item.state})
      }.width('100%')
      if (item.preview.length) {
        Text(item.preview).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
          .fontColor($r('app.color.muted')).fontSize(15)
      }
      Row({space: 8}) {
        Text((item.pinned ? '已置顶  ·  ' : '') + this.cardScope(item.session) + '  ·  ' + item.turns.toString() + ' 轮')
          .layoutWeight(1).fontSize(13).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
          .fontColor(item.pinned ? $r('app.color.tint') : $r('app.color.muted'))
        Button('打开会话').backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
          .onClick(() => { this.onOpen?.(item.session, this.info!); })
        if (this.info!.role !== 'viewer') {
          Button('更多').backgroundColor(Color.Transparent).fontColor($r('app.color.tint'))
            .bindMenu(() => { this.options(item); })
        }
      }.width('100%')
      if (item.question_run && (item.questions ?? 0) > 0) {
        Button('查看提问').width('100%').height(44).type(ButtonType.Normal).borderRadius(12)
          .backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
          .onClick(() => { this.enter('运行记录',item.question_run!); })
      }
    }.padding(16).borderRadius(18).width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.surface'))
  }

  @Builder
  sections() {
    if (this.page() === '收件箱') {
      ActivityCenter({ client:this.client, notices:this.notices, filter:$inboxFilter,
        changed: () => { this.refresh(); }, show: (item:Notice) => { this.show(item); } })
    } else if (this.page() === 'Agent 管理') {
      AgentDirectory({ client:this.client, info:this.info!, active:this.active, changed: () => { this.refresh(); },
        create: (name:string) => {
          this.trail = [];
          this.edit('新建会话');
          if (!projectAgents(this.info, this.formProject).includes(name)) this.selectProject('');
          this.agent = name;
        }
      })
    } else if (this.page() === '模型用量') {
      UsagePanel({ client:this.client, cards:this.cards, active:this.active, signal:this.signal })
    } else if (this.page() !== '工作区') {
      ActivityDetail({ client:this.client, mode:this.page(), role:this.info!.role, active:this.active,
        reference:this.reference, version:this.version, signal:this.signal })
    } else if (this.tab === '回收站') {
      if (!this.trash.some((item: Session) => this.includes(item))) { Text('回收站为空').fontColor($r('app.color.muted')) }
      ForEach(this.trash.filter((item: Session) => this.includes(item)), (item: Session) => {
        Row({space:8}) {
          Text(item.title).layoutWeight(1)
          if (this.info!.role !== 'viewer') { Button('还原').onClick(() => { this.change('restore',item); }) }
        }.padding(14).borderRadius(16).backgroundColor($r('app.color.surface')).width('100%')
      }, (item:Session) => item.id)
    } else {
      TextInput({ text:this.filter,placeholder:'搜索标题、Agent 或最近的任务' }).onChange((value:string) => { this.filter = value; this.limit = 25; })
      if (this.visible().length === 0) { Text('暂无匹配的会话').fontColor($r('app.color.muted')) }
      ForEach(this.visible().slice(0,this.limit), (item:BoardCard) => { this.card(item) })
      if (this.visible().length > this.limit) {
        Button('显示更多').onClick(() => { this.limit += 25; })
      }
    }
  }

  build() {
    Column({space:12}) {
      Row() {
        if (this.trail.length > 0) {
          Button('返回').fontColor($r('app.color.tint')).backgroundColor(Color.Transparent)
            .onClick(() => { this.trail = this.trail.slice(0,-1); })
        }
        Text(this.page()).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.body')).layoutWeight(1)
        Button('刷新').backgroundColor($r('app.color.field')).fontColor($r('app.color.tint')).onClick(() => { this.refresh(); })
        if (this.trail.length === 0) {
          Button('断开').backgroundColor(Color.Transparent).fontColor($r('app.color.tint')).onClick(() => { this.onExit?.(); })
        }
      }.width('100%')
      if (this.error.length > 0) { Text(this.error).fontColor($r('app.color.danger')) }
      Scroll() {
        Column({space:14}) {
          if (!this.trail.length) { this.overview() }
          if (this.info && !this.trail.length) {
            if (this.mode.length > 0) { this.form() }
            if (this.projects().length > 0) {
              this.projectOptions(this.projectFilter, '所有项目', (id: string) => { this.filterProject(id); })
            }
            Scroll() {
              Row({space:6}) {
                ForEach(['会话','待办','归档','回收站'], (name:string) => {
                  Button(name).fontSize(14).backgroundColor(name === this.tab ? $r('app.color.field') : Color.Transparent)
                    .fontColor(name === this.tab ? $r('app.color.tint') : $r('app.color.muted'))
                    .onClick(() => { this.tab = name; this.limit = 25; })
                })
              }
            }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
          }
          if (this.info) { this.sections() }
        }.width('100%')
      }.layoutWeight(1).width('100%')
      if (this.info && !this.trail.length && this.info.role !== 'viewer' && !this.mode.length) {
        Button('新建会话').width('100%').height(48).type(ButtonType.Normal).borderRadius(14)
          .fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent'))
          .onClick(() => { this.edit('新建会话'); })
      }
    }.width('100%').constraintSize({maxWidth:740}).height('100%').padding(16)
  }
}
