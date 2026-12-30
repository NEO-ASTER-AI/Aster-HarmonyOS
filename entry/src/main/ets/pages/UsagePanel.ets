import { RemoteHost, Usage, UsageDay, BoardCard, Totals, sumUsage } from './RemoteHost';

function amount(cost: number | null): string {
  if (cost === null || cost === undefined) return '费用未完整上报';
  if (cost > 0 && cost < 0.0001) return '< USD 0.0001';
  return 'USD ' + cost.toFixed(4);
}

@Component
export struct UsagePanel {
  client?: RemoteHost;
  @Prop cards: BoardCard[];
  @Prop @Watch('refresh') active: boolean;
  @Prop @Watch('refresh') signal: number;
  @State rows: Usage[] = [];
  @State days: UsageDay[] = [];
  @State length: number = 7;
  @State session: string = '';
  @State index: number = 0;
  @State maximum: number = 1;
  @State error: string = '';
  @State loading: boolean = false;
  private sequence: number = 0;
  aboutToAppear(): void { this.load(); }
  aboutToDisappear(): void { this.sequence++; }

  refresh(): void { this.load(); }
  async load(reset: boolean = false): Promise<void> {
    const epoch = ++this.sequence;
    if (!this.active) return;
    this.loading = true;
    this.error = '';
    const date = !reset && this.days.length > this.index ? this.days[this.index].date : '';
    if (reset) { this.rows = []; this.days = []; }
    try {
      const report = await this.client!.report(this.length, this.session);
      if (epoch !== this.sequence) return;
      const days = report.timeline;
      let last = Math.max(0,days.length-1);
      let max = 1;
      for (let i = 0; i < days.length; i++) {
        if (days[i].turns > 0) last = i;
        max = Math.max(max,days[i].input + days[i].output);
      }
      const previous = days.findIndex((day: UsageDay) => day.date === date);
      this.index = previous < 0 ? last : previous;
      this.maximum = max;
      this.rows = report.rows;
      this.days = days;
    } catch (_) { if (epoch === this.sequence) this.error = '用量获取失败，请确认会话后刷新。'; }
    finally { if (epoch === this.sequence) this.loading = false; }
  }
  choose(id: string): void { this.session = id; this.load(true); }
  label(): string {
    if (!this.session.length) return '全部会话';
    return this.cards.find((item:BoardCard) => item.session.id === this.session)?.session.title ?? '所选会话';
  }
  @Builder
  scope() {
    Menu() {
      MenuItem({content:'全部会话'}).onClick(() => { this.choose(''); })
      ForEach(this.cards, (item: BoardCard) => {
        MenuItem({content:item.session.title,labelInfo:item.session.agent}).onClick(() => { this.choose(item.session.id); })
      })
    }
  }
  @Builder
  metric(label: string, value: number) {
    Column({space:4}) {
      Text(value.toString()).fontColor(Color.White).fontSize(22).minFontSize(12).maxFontSize(22).maxLines(1).fontWeight(FontWeight.Bold)
      Text(label).fontColor('#C6D5F1').fontSize(13)
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }
  @Builder
  overview(sum: Totals) {
    Stack({alignContent:Alignment.TopEnd}) {
      Image($r('app.media.aster_orbit')).width(98).height(76).objectFit(ImageFit.Contain).accessibilityLevel('no')
      Column({space: 10}) {
        Text('Token 用量').fontWeight(FontWeight.Bold).fontSize(19).fontColor(Color.White)
        Text(amount(sum.cost_usd)).fontSize(14).fontColor('#86EBD4')
        Row({space:10}) {
          this.metric('输入',sum.input)
          this.metric('输出',sum.output)
          this.metric('缓存读取',sum.cached)
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start).padding(18)
    }.width('100%').borderRadius(20).clip(true)
      .linearGradient({angle:130,colors:[['#0E1E38',0],['#233F6D',1]]})
  }
  @Builder
  numbers(data: Totals) {
    Row() {
      Text('输入  ' + data.input.toString()).layoutWeight(1).fontSize(14).fontColor($r('app.color.tint'))
      Text('输出  ' + data.output.toString()).layoutWeight(1).fontSize(14).fontColor($r('app.color.success'))
    }.width('100%')
    Text(data.turns.toString() + ' 轮  ·  缓存 ' + data.cached.toString() + '  ·  ' + amount(data.cost_usd))
      .fontSize(13).fontColor($r('app.color.muted'))
  }
  @Builder
  chart(day: UsageDay) {
    Column({space:12}) {
      Text('每日用量').fontSize(18).fontColor($r('app.color.body')).fontWeight(FontWeight.Bold)
      Row() {
        ForEach(this.days, (item: UsageDay, index: number) => {
          Column() {
            Column() {
              Column().height(110 * item.output / this.maximum).width('100%').backgroundColor($r('app.color.success'))
              Column().height(110 * item.input / this.maximum).width('100%').backgroundColor($r('app.color.tint'))
            }.width(this.days.length > 30 ? '90%' : '66%').constraintSize({maxWidth: 34})
          }.layoutWeight(1).height(112).justifyContent(FlexAlign.End)
            .backgroundColor(this.index === index ? $r('app.color.field') : Color.Transparent)
            .accessibilityText(item.date + ' 输入 ' + item.input.toString() + ' 输出 ' + item.output.toString())
            .onClick(() => { this.index = index; })
        })
      }.width('100%').height(112).alignItems(VerticalAlign.Bottom)
      Divider().color($r('app.color.line'))
      Row() {
        Button('前一天').fontSize(14).enabled(this.index > 0)
          .backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
          .onClick(() => { this.index = Math.max(0, this.index - 1); })
        Text(day.date).fontColor($r('app.color.body')).fontSize(14).layoutWeight(1).textAlign(TextAlign.Center)
        Button('后一天').fontSize(14).enabled(this.index + 1 < this.days.length)
          .backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
          .onClick(() => { this.index = Math.min(this.days.length - 1, this.index + 1); })
      }.width('100%')
      if (day.turns > 0) { this.numbers(day) }
      else { Text('当日没有用量记录').fontColor($r('app.color.muted')).fontSize(14) }
    }.padding(16).borderRadius(18).backgroundColor($r('app.color.surface')).width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column({space:14}) {
      Row({space: 4}) {
        ForEach([7,30,90,0], (count:number) => {
          Button(count > 0 ? count.toString() + ' 天' : '累计').fontSize(14).type(ButtonType.Normal).borderRadius(12)
            .layoutWeight(1).padding(0).fontColor(this.length === count ? $r('app.color.tint') : $r('app.color.muted'))
            .backgroundColor(this.length === count ? $r('app.color.field') : Color.Transparent)
            .onClick(() => { this.length = count; this.load(true); })
        })
      }.width('100%')
      Button(this.label() + '   ▾').fontColor($r('app.color.tint')).backgroundColor($r('app.color.field')).width('100%')
        .bindMenu(() => { this.scope(); })
      if (this.error.length) { Text(this.error).fontColor($r('app.color.danger')) }
      if (this.rows.length === 0) {
        if (this.loading) { LoadingProgress().width(32).height(32) }
        else if (!this.error.length) { Text('暂无用量记录').padding(32).fontColor($r('app.color.muted')) }
      } else {
        this.overview(sumUsage(this.rows))
        Text('按 UTC 自然日汇总，缓存读取已计入输入。').fontSize(13).fontColor($r('app.color.muted'))
        if (this.days.length > this.index) { this.chart(this.days[this.index]) }
        ForEach(this.rows, (row: Usage) => {
          Column({space:10}) {
            Text(row.model || '未指定模型').fontColor($r('app.color.body')).fontWeight(FontWeight.Bold).fontSize(17)
            Text(row.agent + '  ·  ' + row.provider).fontSize(14).fontColor($r('app.color.muted'))
            this.numbers(row)
          }.padding(16).width('100%').borderRadius(18).backgroundColor($r('app.color.surface')).alignItems(HorizontalAlign.Start)
        })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
