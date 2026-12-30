export function roleName(value: string): string {
  const roles: Record<string, string> = {
    'admin': '管理员', 'maintainer': '维护者', 'reviewer': '审批人', 'operator': '操作员', 'viewer': '只读'
  };
  return roles[value] ?? value;
}

export function statusName(value: string): string {
  const states: Record<string, string> = {
    'running': '执行中', 'completed': '已完成', 'queued': '排队中', 'paused': '队列暂停', 'pending': '待审批',
    'cancelling': '停止中', 'cancelled': '已取消', 'interrupted': '已中断', 'approved': '已批准',
    'question': '待回答', 'ready': '已就绪', 'approval': '待审批', 'paused_run': '已暂停',
    'rejected': '已拒绝', 'idle': '就绪', 'failed': '失败'
  };
  return states[value] ?? value;
}

export function receiptName(value: string): string {
  const names: Record<string,string> = {
    'pending': '等待发送', 'sending': '等待回执', 'injected': '已送达', 'rejected': 'Agent 已拒绝',
    'prompt_required': '需另发一轮', 'unsent': '未发送'
  };
  return names[value] ?? '送达未知';
}

export function scopeName(value: string): string {
  if (value === 'project') return '同项目';
  if (value === 'host') return '整台主机';
  return '此会话';
}

export function requiresReview(kind: string): boolean {
  return kind === 'admin' || kind === 'maintainer' || kind === 'reviewer';
}

@Component
export struct StatusBadge {
  @Prop state: string;
  tone(): Resource {
    if (this.state === 'completed' || this.state === 'approved') return $r('app.color.success');
    if (this.state === 'failed' || this.state === 'rejected') return $r('app.color.danger');
    if (['pending', 'question', 'approval', 'paused', 'paused_run'].includes(this.state)) return $r('app.color.warning');
    return $r('app.color.tint');
  }
  build() {
    Text(statusName(this.state)).fontSize(13).fontWeight(FontWeight.Medium)
      .fontColor(this.tone()).padding({left:10,right:10,top:5,bottom:5})
      .backgroundColor($r('app.color.background')).borderRadius(12)
  }
}

@Component
export struct Header {
  build() {
    Stack({alignContent: Alignment.End}) {
      Image($r('app.media.aster_orbit')).width('49%').height(124).objectFit(ImageFit.Contain)
        .accessibilityLevel('no')
      Column({space:7}) {
        Text('Aster').fontSize(32).fontWeight(FontWeight.Bold).fontColor(Color.White)
        Text('连接远程工作区').fontSize(14).fontColor('#C8D6F3')
      }.alignItems(HorizontalAlign.Start).width('100%').padding({left:22})
    }.width('100%').borderRadius(24).clip(true)
      .linearGradient({angle:130,colors:[['#0E1E38',0],['#233F6D',1]]})
  }
}
