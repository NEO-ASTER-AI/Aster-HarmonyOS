import { AgentQuestion, QuestionField, QuestionOption, ReplyField, toggleChoice, repliesValid } from './RemoteHost';

export function receiptLabel(state: string): string {
  if (state === 'accepted') return '已回答';
  if (state === 'declined') return '已拒绝回答';
  if (state === 'cancelled') return '已取消提问';
  return '问题已失效';
}

function choices(field: QuestionField): QuestionOption[] {
  if (field.kind !== 'boolean') return field.options;
  const result: QuestionOption[] = [
    {value:'true', label:'是', hint:''}, {value:'false', label:'否', hint:''}
  ];
  return result;
}

function summary(field: QuestionField): string {
  let label = field.required ? '必填' : '选填';
  const unit = field.kind === 'multi' ? ' 项' : field.kind === 'text' ? ' 字' : '';
  if (field.kind === 'multi') label += '  ·  多选';
  if (field.min !== null && field.max !== null) label += '  ·  ' + field.min + ' – ' + field.max + unit;
  else if (field.min !== null) label += '  ·  至少 ' + field.min + unit;
  else if (field.max !== null) label += '  ·  最多 ' + field.max + unit;
  return label;
}

@Component
export struct QuestionPanel {
  item?: AgentQuestion;
  @Link rows: ReplyField[];
  @Prop disabled: boolean;
  onSubmit?: (action:string) => void;

  pick(field: QuestionField, index: number, option: QuestionOption): void {
    const changed = this.rows.slice();
    changed[index] = toggleChoice(field,changed[index],option.value);
    this.rows = changed;
  }
  selected(index: number, option: QuestionOption): boolean {
    return this.rows[index]?.selection.includes(option.value) ?? false;
  }
  typed(field: QuestionField, index: number): string {
    if (field.free_text) return this.rows[index]?.extra ?? '';
    return this.rows[index]?.selection[0] ?? '';
  }
  input(field: QuestionField, index: number, value: string): void {
    const changed = this.rows.slice();
    const row: ReplyField = {key:field.key, selection:value.length > 0 ? [value] : [], extra:value};
    changed[index] = row;
    this.rows = changed;
  }

  @Builder
  choice(field: QuestionField, index: number, option: QuestionOption) {
    Row({space:10}) {
      Text(this.selected(index,option) ? '✓' : (field.kind === 'multi' ? '□' : '○'))
        .fontColor($r('app.color.tint')).fontWeight(FontWeight.Bold).fontSize(20)
      Column({space:4}) {
        Text(option.label).fontSize(16).fontWeight(FontWeight.Medium)
        if (option.label !== option.value && field.kind !== 'boolean') {
          Text(option.value).fontFamily('monospace').fontSize(13).fontColor($r('app.color.muted'))
        }
        if (option.hint.length) { Text(option.hint).fontSize(14).fontColor($r('app.color.muted')) }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.padding(12).width('100%').constraintSize({minHeight:48}).borderRadius(12)
      .backgroundColor(this.selected(index,option) ? $r('app.color.field') : $r('app.color.background'))
      .accessibilityGroup(true).accessibilityText((this.selected(index,option) ? '已选择 ' : '') + option.label)
      .onClick(() => { this.pick(field,index,option); })
  }

  @Builder
  field(field: QuestionField, index: number) {
    Column({space:10}) {
      Text(summary(field)).fontSize(13).fontColor($r('app.color.tint'))
      Text(field.label).fontSize(18).fontWeight(FontWeight.Bold)
      if (field.description.length > 0) {
        Text(field.description).fontSize(14).fontColor($r('app.color.muted'))
      }
      ForEach(choices(field), (option: QuestionOption) => {
        this.choice(field,index,option)
      }, (option: QuestionOption) => option.value)
      if (field.free_text || (field.kind !== 'boolean' && !field.options.length)) {
        TextInput({text:this.typed(field,index), placeholder:field.free_text ? '其他答案' :
            field.kind === 'integer' ? '填写整数' : field.kind === 'number' ? '填写数字' : '填写回答'})
          .width('100%').backgroundColor($r('app.color.field')).borderRadius(14)
          .enableAutoFill(false).accessibilityText(field.label)
          .onChange((value:string) => {this.input(field,index,value);})
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(16).borderRadius(18)
      .backgroundColor($r('app.color.surface'))
  }

  build() {
    Column({space:12}) {
      Scroll() {
        Column({space:14}) {
          Text(this.item!.agent + '  ·  等待回答').fontWeight(FontWeight.Medium).fontColor($r('app.color.warning'))
          Text(this.item!.form.message).fontSize(21).fontWeight(FontWeight.Bold).copyOption(CopyOptions.LocalDevice)
          ForEach(this.item!.form.fields, (field: QuestionField,index:number) => {
            this.field(field,index)
          }, (field: QuestionField) => field.key)
        }.alignItems(HorizontalAlign.Start).width('100%')
      }.width('100%').layoutWeight(1)
      Text('回答将发给该 Agent，请勿填写密码或密钥。').fontSize(13).fontColor($r('app.color.muted'))
      Row({space:8}) {
        Button('拒绝').backgroundColor($r('app.color.field')).fontColor($r('app.color.danger'))
          .enabled(!this.disabled).onClick(() => { this.onSubmit?.('decline'); })
        Button('取消提问').backgroundColor($r('app.color.field')).fontColor($r('app.color.tint'))
          .enabled(!this.disabled).onClick(() => { this.onSubmit?.('cancel'); })
        Button('发送回答').backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
          .enabled(!this.disabled && repliesValid(this.item!,this.rows)).layoutWeight(1)
          .onClick(() => { this.onSubmit?.('accept'); })
      }.width('100%')
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
