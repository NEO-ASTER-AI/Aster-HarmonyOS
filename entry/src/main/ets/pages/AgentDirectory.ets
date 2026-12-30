import { RemoteHost, AgentProfile, AgentRuntime, HostStatus, agentProfiles, agentLabel, mayControl } from './RemoteHost';
import { roleName, StatusBadge } from './Style';

@Component
export struct AgentDirectory {
  client?: RemoteHost;
  changed?: () => void;
  create?: (name: string) => void;
  @Prop info: HostStatus;
  @Prop active: boolean;
  @State query: string = '';
  @State error: string = '';
  @State sending: boolean = false;
  @State expanded: string = '';
  @State operation: string = '';
  @State confirmation: AgentProfile | undefined = undefined;
  @State limit: number = 20;

  agents(): AgentProfile[] {
    const q = this.query.trim().toLowerCase();
    return agentProfiles(this.info).filter((a: AgentProfile) =>
      (a.name + ' ' + this.caption(a)).toLowerCase().includes(q));
  }
  caption(a: AgentProfile): string {
    const source = a.protocol ? (a.discovered ? '自动发现' : '配置文件') : '';
    return [a.protocol.toUpperCase(), source, a.provider ?? '', a.model ?? '']
      .filter((value: string) => value.length > 0).join('  ·  ');
  }
  total(kind: string): string {
    let count = 0;
    for (const item of agentProfiles(this.info)) {
      const live = item.runtime;
      if (!live) continue;
      if (kind === 'running') count += live.active.length;
      else if (kind === 'queued') count += live.queued;
      else if (kind === 'approvals') count += live.approvals;
      else if (!live.enabled) count += 1;
    }
    return count.toString();
  }
  capacity(state: AgentRuntime): number {
    return Math.max(1, Math.min(state.workers,state.concurrency ?? state.workers));
  }
  choices(s: AgentRuntime): SelectOption[] {
    const options: SelectOption[] = [{ value:'跟随服务器（' + s.workers.toString() + '）' }];
    for (let i = 1; i <= Math.min(64,s.workers); i++) options.push({value: i.toString() + ' 个任务'});
    return options;
  }
  confirm(item: AgentProfile, action: string): void {
    this.confirmation = item;
    this.operation = action;
    this.error = '';
  }
  async submit(item: AgentProfile, op: string, capacity: number | null = null): Promise<void> {
    if (this.sending || !this.active || !mayControl(this.info.role) || !item.runtime) return;
    this.confirmation = undefined;
    const latest = agentProfiles(this.info).find((profile: AgentProfile) => profile.name === item.name)?.runtime;
    if (!latest || latest.revision !== item.runtime.revision ||
      ((op === 'stop' || op === 'restart') && latest.active.join(',') !== item.runtime.active.join(','))) {
      this.error = '任务或设置已变化，请核对后重试。';
      return;
    }
    this.sending = true;
    this.error = '';
    try {
      await this.client!.controlAgent(item,op,capacity);
      this.expanded = '';
    } catch (e) {
      const message = (e as Error).message;
      this.error = message === 'HTTP 400' ? '任务或设置已变化，请核对后重试。' :
        message === 'HTTP 403' ? '此设备没有调度权限。' : '未能确认操作结果，请刷新服务器状态。';
    } finally {
      this.sending = false;
      this.changed?.();
    }
  }

  @Builder
  metric(caption:string, value:string, banner:boolean) {
    Column({space:3}) {
      Text(value).fontSize(20).fontWeight(FontWeight.Bold).fontColor(banner ? Color.White : $r('app.color.body'))
      Text(caption).fontSize(13).fontColor(banner ? '#CADAF4' : $r('app.color.muted'))
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
  }

  @Builder
  summary() {
    Stack({alignContent:Alignment.TopEnd}) {
      Image($r('app.media.aster_orbit')).width(98).height(72).objectFit(ImageFit.Contain).accessibilityLevel('no')
      Column({space:12}) {
        Text(this.info.agents.length.toString() + ' 个 Agent  ·  ' + roleName(this.info.role))
          .fontSize(17).fontWeight(FontWeight.Bold).fontColor(Color.White)
        if (this.info.agent_details?.[0]?.runtime) {
          Text(this.total('paused') + ' 个暂停调度').fontColor('#96EAD5').fontSize(13)
          Row() {
            this.metric('执行中',this.total('running'),true)
            this.metric('排队',this.total('queued'),true)
            this.metric('待审批',this.total('approvals'),true)
          }.width('100%')
        }
      }.alignItems(HorizontalAlign.Start).padding(18).width('100%')
    }.width('100%').borderRadius(20).clip(true)
      .linearGradient({angle:130,colors:[['#0E1E38',0],['#233F6D',1]]})
  }

  @Builder
  review(item:AgentProfile) {
    Column({space:10}) {
      Text((this.operation === 'restart' ? '确认重启 ' : '确认停止 ') + item.name + '？')
        .fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.danger'))
      if (item.runtime!.active.length > 0) {
        Text('将中断 ' + item.runtime!.active.length.toString() + ' 个任务，已写入的文件会保留，任务不会自动重做。')
          .fontSize(14).fontColor($r('app.color.body'))
      }
      Text(this.operation === 'restart' ? '清除外部程序的续接状态。下一轮使用会话历史，排队任务继续执行。' :
        '暂停此 Agent 的调度。恢复后继续执行排队任务。').fontSize(14).fontColor($r('app.color.body'))
      Row({space:10}) {
        Button('取消').layoutWeight(1).backgroundColor($r('app.color.surface')).fontColor($r('app.color.tint'))
          .onClick(() => { this.confirmation = undefined; })
        Button(this.operation === 'restart' ? '确认重启' : '确认停止').layoutWeight(1)
          .backgroundColor($r('app.color.danger')).fontColor($r('app.color.surface'))
          .onClick(() => { this.submit(item,this.operation); })
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).borderRadius(14).padding(14).backgroundColor($r('app.color.background'))
  }

  @Builder
  settings(item:AgentProfile) {
    Row({space:8}) {
      Text('并发上限').fontSize(14).fontColor($r('app.color.muted')).layoutWeight(1)
      Select(this.choices(item.runtime!)).value(item.runtime!.concurrency === null ?
        '跟随服务器（' + item.runtime!.workers.toString() + '）' : this.capacity(item.runtime!).toString() + ' 个任务')
        .onSelect((index:number) => {
          if (index >= 0) this.submit(item,'limit',index === 0 ? null : index);
        })
    }.width('100%')
    Row({space:8}) {
      Button('停止 Agent').layoutWeight(1).fontSize(14).type(ButtonType.Normal).borderRadius(12)
        .fontColor($r('app.color.danger')).backgroundColor($r('app.color.background'))
        .onClick(() => { this.confirm(item,'stop'); })
      Button('重启 Agent').layoutWeight(1).fontSize(14).type(ButtonType.Normal).borderRadius(12)
        .fontColor($r('app.color.danger')).backgroundColor($r('app.color.background'))
        .onClick(() => { this.confirm(item,'restart'); })
    }.width('100%')
  }

  @Builder
  card(item:AgentProfile) {
    Column({space:12}) {
      Row({space:8}) {
        Text(item.name).fontColor($r('app.color.body')).fontSize(19).fontWeight(FontWeight.Bold)
          .maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).layoutWeight(1)
        if (item.runtime) { StatusBadge({ state:agentLabel(item.runtime) }) }
      }.width('100%')
      if (this.caption(item).length > 0) {
        Text(this.caption(item)).maxLines(2).fontColor($r('app.color.muted')).fontSize(14)
      }
      if (item.runtime) {
        Row() {
          this.metric('并发',item.runtime.active.length.toString() + ' / ' + this.capacity(item.runtime).toString(),false)
          this.metric('排队',item.runtime.queued.toString(),false)
          this.metric('会话',item.runtime.sessions.toString(),false)
        }.width('100%')
        Progress({value:Math.min(this.capacity(item.runtime),item.runtime.active.length),
          total:this.capacity(item.runtime),type:ProgressType.Linear}).width('100%')
          .color(item.runtime.enabled ? $r('app.color.accent') : $r('app.color.warning'))
          .backgroundColor($r('app.color.field'))
      }
      if (this.info.role !== 'viewer') {
        Row({space:6}) {
          Button('新建会话').type(ButtonType.Normal).height(44).fontSize(14).borderRadius(12).layoutWeight(1)
            .backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
            .onClick(() => { this.create?.(item.name); })
          if (item.runtime && mayControl(this.info.role)) {
            Button(item.runtime.enabled ? '暂停调度' : '恢复调度').layoutWeight(1).fontSize(14)
              .type(ButtonType.Normal).height(44).borderRadius(12)
              .fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
              .onClick(() => { this.submit(item,item.runtime!.enabled ? 'drain' : 'resume'); })
            Button(this.expanded === item.name ? '收起' : '管理').fontSize(14).type(ButtonType.Normal).height(44)
              .borderRadius(12).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
              .onClick(() => {
                this.confirmation = undefined;
                this.expanded = this.expanded === item.name ? '' : item.name;
              })
          }
        }.width('100%')
        if (item.runtime && mayControl(this.info.role) && this.expanded === item.name) {
          if (this.confirmation && this.confirmation.name === item.name) { this.review(this.confirmation) }
          else { this.settings(item) }
        }
      }
    }.width('100%').enabled(!this.sending && this.active).padding(16).backgroundColor($r('app.color.surface'))
      .borderRadius(18).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({space:12}) {
      this.summary()
      if (this.error.length > 0) { Text(this.error).fontColor($r('app.color.danger')) }
      TextInput({text:this.query,placeholder:'筛选名称、协议或模型'})
        .onChange((value:string) => { this.query = value; this.limit = 20; this.confirmation = undefined; })
      if (this.agents().length === 0) { Text('没有匹配的 Agent').fontColor($r('app.color.muted')) }
      ForEach(this.agents().slice(0,this.limit),(item:AgentProfile) => { this.card(item) })
      if (this.agents().length > this.limit) {
        Button('显示更多').onClick(() => { this.limit += 20; })
      }
    }.width('100%')
  }
}
