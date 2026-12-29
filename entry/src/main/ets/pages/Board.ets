import { RemoteHost, BoardCard, HostStatus, Session, Notice, Usage } from './RemoteHost';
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
  @State usage: Usage[] = [];
  @State filter: string = '';
  @State tab: string = '会话';
  @State mode: string = '';
  @State subject: string = '';
  @State agent: string = '';
  @State title: string = '';
  @State prompt: string = '';
  @State error: string = '';
  @State busy: boolean = false;
  private sequence: number = 0;

  aboutToAppear(): void { this.refresh(); }
  aboutToDisappear(): void { this.sequence++; }
  resume(): void { if (this.active) this.refresh(); else this.sequence++; }
  async refresh(): Promise<void> {
    const epoch = ++this.sequence;
    try {
      const info = await this.client!.call<HostStatus>('status');
      const cards = await this.client!.call<BoardCard[]>('board');
      const trash = await this.client!.call<Session[]>('trash');
      if (epoch !== this.sequence) return;
      this.cards = cards;
      this.trash = trash;
      this.info = info;
      this.error = '';
      if (this.tab === '通知') {
        const notices = await this.client!.call<Notice[]>('inbox');
        if (epoch === this.sequence) this.notices = notices;
      } else if (this.tab === '用量') {
        const usage = await this.client!.call<Usage[]>('usage');
        if (epoch === this.sequence) this.usage = usage;
      }
    } catch (_) { if (epoch === this.sequence) this.error = '同步失败，请检查连接并刷新。'; }
  }

  edit(mode: string, session?: Session): void {
    this.mode = mode;
    this.subject = session?.id ?? '';
    this.agent = session?.agent ?? this.info?.agents[0] ?? '';
    this.title = session?.title ?? '';
    this.prompt = '';
    if (session && mode !== '重命名') this.title += ' · ' + mode;
  }

  async apply(): Promise<void> {
    if (this.busy || !this.title.trim().length || !this.agent.length) return;
    this.busy = true;
    const epoch = this.sequence;
    const args: Record<string, string> = {'title': this.title.trim()};
    let method = 'create';
    if (this.subject.length > 0) args['session'] = this.subject;
    if (this.mode === '重命名') method = 'rename';
    else if (this.mode === '复制分支') method = 'fork';
    else {
      args['agent'] = this.agent;
      if (this.mode === '子代理' || this.mode === '任务交接') {
        args['kind'] = this.mode === '子代理' ? 'subagent' : 'handoff';
        method = 'branch';
        if (this.prompt.trim().length > 0) args['prompt'] = this.prompt.trim();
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
      if (op === 'pause_queue') args['paused'] = flag;
      await this.client!.call<Object>(op,args);
      await this.refresh();
    } catch (_) { this.error = '操作未被接受，请检查待处理任务和权限。'; }
    finally { this.busy = false; }
  }

  count(kind: string): number {
    let total = 0;
    for (const item of this.cards) {
      if (!item.session.archived) {
        if (kind === 'active') total++;
        else if (kind === 'running' && item.state === 'running') total++;
        else if (kind === 'pending') total += item.pending;
      }
    }
    return total;
  }
  visible(): BoardCard[] {
    const query = this.filter.trim().toLowerCase();
    return this.cards.filter((c:BoardCard) => c.session.archived === (this.tab === '归档') &&
      (c.session.title + ' ' + c.session.agent + ' ' + c.preview).toLowerCase().includes(query));
  }
  async markRead(): Promise<void> {
    let through = 0;
    for (const note of this.notices) through = Math.max(through, note.seq);
    try {
      await this.client!.call<Object>('mark_read', {'through':through});
      await this.refresh();
    } catch (_) { this.error = '无法更新已读状态'; }
  }
  visit(id: string): void {
    const card = this.cards.find((item: BoardCard) => item.session.id === id);
    if (card) this.onOpen?.(card.session, this.info!);
  }

  @Builder
  metric(label: string, value: number) {
    Column({space: 4}) {
      Text(value.toString()).fontSize(26).fontWeight(FontWeight.Bold).fontColor($r('app.color.tint'))
      Text(label).fontSize(13).fontColor($r('app.color.muted'))
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
  }
  @Builder
  overview() {
    Column({space: 18}) {
      Row({space: 12}) {
        Image($r('app.media.aster_mark')).width(40).height(40).borderRadius(12)
        Column({space: 4}) {
          Text(this.origin.replace('https://','')).fontSize(17).fontWeight(FontWeight.Bold)
            .maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}).fontColor($r('app.color.body'))
          if (this.info) {
            Text(this.info.agents.length.toString() + ' 个 Agent   ·   ' + roleName(this.info.role))
              .fontSize(13).fontColor($r('app.color.muted'))
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button('刷新').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.refresh(); })
      }.width('100%')
      if (this.info) {
        Row() {
          this.metric('活跃会话', this.count('active'))
          this.metric('执行中', this.count('running'))
          this.metric('待审批', this.count('pending'))
        }.width('100%')
      } else {
        LoadingProgress().width(28).height(28)
      }
    }.padding(18).borderRadius(20).backgroundColor($r('app.color.surface')).width('100%')
  }

  @Builder
  form() {
    Column({space:10}) {
      Text(this.mode).fontSize(18).fontWeight(FontWeight.Bold)
      TextInput({text:this.title,placeholder:'会话标题'}).onChange((value:string) => { this.title = value; })
      if (this.mode !== '重命名' && this.mode !== '复制分支') {
        Scroll() {
          Row({space:8}) {
            ForEach(this.info!.agents, (name:string) => {
              Button(name).fontColor(this.agent === name ? $r('app.color.on_accent') : $r('app.color.tint'))
                .backgroundColor(this.agent === name ? $r('app.color.accent') : $r('app.color.field'))
                .onClick(() => { this.agent = name; })
            }, (name:string) => name)
          }
        }.scrollable(ScrollDirection.Horizontal)
      }
      if (this.mode === '子代理' || this.mode === '任务交接') {
        TextArea({text:this.prompt,placeholder:'交给 Agent 的任务'}).height(96)
          .onChange((value:string) => { this.prompt = value; })
        if (this.mode === '任务交接') {
          Text('会向目标 Agent 复制已完成的对话。').fontSize(13).fontColor($r('app.color.warning'))
        }
      }
      Row({space:10}) {
        Button('取消').layoutWeight(1).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.mode = ''; })
        Button('确定').layoutWeight(1).fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent'))
          .enabled(!this.busy && this.title.trim().length > 0 && (this.mode !== '子代理' || this.prompt.trim().length > 0))
          .onClick(() => { this.apply(); })
      }
    }.padding(16).width('100%').backgroundColor($r('app.color.surface')).borderRadius(20)
  }

  @Builder
  options(item: BoardCard) {
    Menu() {
      if (!item.session.archived) {
        ForEach(['重命名','复制分支','子代理','任务交接'], (method:string) => {
          MenuItem({content:method}).onClick(() => { this.edit(method,item.session); })
        })
        MenuItem({content:item.paused ? '恢复队列' : '暂停队列'})
          .onClick(() => { this.change('pause_queue',item.session,!item.paused); })
      }
      MenuItem({content:item.session.archived ? '恢复会话' : '归档会话'})
        .onClick(() => { this.change('archive',item.session,!item.session.archived); })
      MenuItem({content:'移入回收站'}).onClick(() => { this.change('delete',item.session); })
    }
  }
  @Builder
  card(item: BoardCard) {
    Column({space:10}) {
      Row({space:8}) {
        Text(item.session.title).fontWeight(FontWeight.Bold).fontSize(18).layoutWeight(1)
          .fontColor($r('app.color.body')).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
        StatusBadge({state:item.pending > 0 ? 'pending' : item.paused ? 'paused' : item.state})
      }.width('100%')
      if (item.preview.length) {
        Text(item.preview).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
          .fontColor($r('app.color.muted')).fontSize(15)
      }
      Row({space: 8}) {
        Text(item.session.agent + '  ·  ' + item.turns.toString() + ' 轮').layoutWeight(1).fontSize(13)
          .fontColor($r('app.color.muted'))
        Button('打开会话').backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
          .onClick(() => { this.onOpen?.(item.session, this.info!); })
        if (this.info!.role !== 'viewer') {
          Button('更多').backgroundColor(Color.Transparent).fontColor($r('app.color.tint'))
            .bindMenu(() => { this.options(item); })
        }
      }.width('100%')
    }.padding(16).borderRadius(18).width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.surface'))
  }

  @Builder
  sections() {
    if (this.tab === '通知') {
      if (this.notices.length > 0) {
        Button('全部已读').backgroundColor($r('app.color.field')).fontColor($r('app.color.tint')).onClick(() => { this.markRead(); })
      } else { Text('暂无通知').fontColor($r('app.color.muted')) }
      ForEach(this.notices, (note: Notice) => {
        Column({space: 6}) {
          Text(note.title).fontWeight(note.seen ? FontWeight.Regular : FontWeight.Bold)
          Text(note.kind).fontSize(13).fontColor($r('app.color.muted'))
        }.padding(16).borderRadius(16).width('100%').backgroundColor($r('app.color.surface'))
          .alignItems(HorizontalAlign.Start).onClick(() => { this.visit(note.session); })
      }, (note:Notice) => note.seq.toString()+note.seen.toString())
    } else if (this.tab === '用量') {
      if (this.usage.length === 0) { Text('暂无用量报告').fontColor($r('app.color.muted')) }
      ForEach(this.usage, (data: Usage) => {
        Column({space:6}) {
          Text(data.agent + '  ·  ' + data.model).fontWeight(FontWeight.Bold)
          Text(data.provider + '   ' + data.turns.toString() + ' 轮').fontColor($r('app.color.muted')).fontSize(14)
          Text('输入 ' + data.input.toString() + '   ·   输出 ' + data.output.toString()).fontColor($r('app.color.tint'))
        }.padding(16).borderRadius(16).width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.surface'))
      })
    } else if (this.tab === '回收站') {
      if (this.trash.length === 0) { Text('回收站为空').fontColor($r('app.color.muted')) }
      ForEach(this.trash, (item: Session) => {
        Row({space:8}) {
          Text(item.title).layoutWeight(1)
          if (this.info!.role !== 'viewer') { Button('还原').onClick(() => { this.change('restore',item); }) }
        }.padding(14).borderRadius(16).backgroundColor($r('app.color.surface')).width('100%')
      }, (item:Session) => item.id)
    } else {
      TextInput({ text:this.filter,placeholder:'搜索标题、Agent 或最近的任务' }).onChange((value:string) => { this.filter = value; })
      if (this.visible().length === 0) { Text('暂无匹配的会话').fontColor($r('app.color.muted')) }
      ForEach(this.visible(), (item:BoardCard) => { this.card(item) })
    }
  }

  build() {
    Column({space:12}) {
      Row() {
        Text('工作区').fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.body')).layoutWeight(1)
        Button('断开').backgroundColor(Color.Transparent).fontColor($r('app.color.tint')).onClick(() => { this.onExit?.(); })
      }.width('100%')
      if (this.error.length > 0) { Text(this.error).fontColor($r('app.color.danger')) }
      Scroll() {
        Column({space:14}) {
          this.overview()
          if (this.info) {
            if (this.mode.length > 0) { this.form() }
            Scroll() {
              Row({space:6}) {
                ForEach(['会话','归档','回收站','通知','用量'], (name:string) => {
                  Button(name).fontSize(14).backgroundColor(name === this.tab ? $r('app.color.field') : Color.Transparent)
                    .fontColor(name === this.tab ? $r('app.color.tint') : $r('app.color.muted'))
                    .onClick(() => { this.tab = name; this.refresh(); })
                })
              }
            }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
            this.sections()
          }
        }.width('100%')
      }.layoutWeight(1).width('100%')
      if (this.info && this.info.role !== 'viewer' && !this.mode.length) {
        Button('新建会话').width('100%').height(48).type(ButtonType.Normal).borderRadius(14)
          .fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent'))
          .onClick(() => { this.edit('新建会话'); })
      }
    }.width('100%').constraintSize({maxWidth:740}).height('100%').padding(16)
  }
}
