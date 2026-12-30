import { TurnProgress, PlanStep, ToolActivity, toolLabel, progressFocus, progressSummary } from './RemoteHost';

function caption(value: string): string {
  const captions: Record<string,string> = {
    'completed':'已完成', 'pending':'待开始', 'running':'进行中',
    'failed':'失败', 'cancelled':'已取消', 'declined':'已拒绝'
  };
  return captions[value] ?? '未确认';
}

function priority(item: PlanStep): string {
  if (item.priority === 'high') return '高优先级';
  if (item.priority === 'medium') return '中优先级';
  if (item.priority === 'low') return '低优先级';
  return '';
}

function info(item: ToolActivity): string {
  const parts: string[] = [];
  if (item.name) parts.push(item.name);
  if (item.started !== null && item.started >= 0 && item.updated >= item.started &&
    ['completed','failed','declined','cancelled'].includes(item.state)) {
    const secs = item.updated - item.started;
    parts.push(secs === 0 ? '< 1 秒' : secs.toString() + ' 秒');
  }
  return parts.join('  ·  ');
}

@Component
export struct ProgressPanel {
  task: string = '';
  data?: TurnProgress;
  @Link expanded: string[];

  toggle(): void {
    if (this.expanded.includes(this.task)) {
      this.expanded = this.expanded.filter((key: string) => this.task !== key);
    } else {
      this.expanded = this.expanded.concat([this.task]);
    }
  }

  tone(value: string): Resource {
    if (value === 'completed') return $r('app.color.success');
    if (value === 'failed') return $r('app.color.danger');
    if (value === 'running') return $r('app.color.tint');
    if (value === 'pending' || value === 'cancelled') return $r('app.color.muted');
    return $r('app.color.warning');
  }

  @Builder
  line(label: string, state: string, meta: string, position: number) {
    Row({space:9}) {
      if (position > 0) {
        Text(position.toString().padStart(2,'0')).fontFamily('monospace').fontSize(12)
          .fontColor(this.tone(state)).backgroundColor($r('app.color.surface')).padding(7).borderRadius(12)
      }
      Column({space:3}) {
        Text(label).fontSize(15).copyOption(CopyOptions.LocalDevice)
        if (meta.length) { Text(meta).fontSize(12).fontColor($r('app.color.muted')) }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text(caption(state)).fontSize(13).fontColor(this.tone(state))
    }.width('100%')
  }

  @Builder
  detail(data: TurnProgress) {
    if (data.plan.length) {
      Text(data.more_steps ? '执行计划  ·  前 64 步' : '执行计划')
        .fontColor($r('app.color.tint')).fontSize(13).fontWeight(FontWeight.Medium)
      ForEach(data.plan, (row:PlanStep, index:number) => {
        this.line(row.text, row.state, priority(row), index + 1)
      })
    }
    if (data.tools.length) {
      Text(data.more_tools ? '工具记录  ·  最近 32 项' : '工具记录')
        .fontColor($r('app.color.tint')).fontSize(13).fontWeight(FontWeight.Medium)
      ForEach(data.tools, (tool: ToolActivity) => {
        this.line(toolLabel(tool.kind), tool.state, info(tool), 0)
      })
    }
  }

  build() {
    Column({space:11}) {
      Row({space:8}) {
        Text(progressSummary(this.data!)).fontSize(14).fontWeight(FontWeight.Medium).layoutWeight(1)
        Button(this.expanded.includes(this.task) ? '收起' : '展开')
          .fontColor($r('app.color.tint')).backgroundColor($r('app.color.surface')).fontSize(14)
          .onClick(() => { this.toggle(); })
      }.width('100%')
      if (this.data!.plan.length) {
        Row({space:this.data!.plan.length > 24 ? 1 : 3}) {
          ForEach(this.data!.plan,(step:PlanStep) => {
            Row().height(5).layoutWeight(1).borderRadius(3)
              .backgroundColor(step.state === 'pending' ? $r('app.color.line') : this.tone(step.state))
          })
        }.width('100%')
      }
      if (this.expanded.includes(this.task)) {
        this.detail(this.data!)
      } else if (progressFocus(this.data!)) {
        this.line(progressFocus(this.data!)!.text, progressFocus(this.data!)!.state, '', 0)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(12)
      .backgroundColor($r('app.color.background')).borderRadius(15)
  }
}
