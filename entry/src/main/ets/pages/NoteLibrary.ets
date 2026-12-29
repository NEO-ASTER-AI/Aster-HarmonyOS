import { Note, NoteRef, Parameter, RemoteHost } from './RemoteHost';
import { scopeName } from './Style';

@Component
export struct NoteLibrary {
  client?: RemoteHost;
  @Prop sid: string;
  @Prop role: string;
  @Link selected: Note[];
  onChanged?: () => void;
  @State records: Note[] = [];
  @State deleted: boolean = false;
  @State query: string = '';
  @State title: string = '';
  @State content: string = '';
  @State scope: string = 'session';
  @State editing: boolean = false;
  @State busy: boolean = false;
  @State error: string = '';
  private original?: Note;
  private generation: number = 0;

  aboutToAppear(): void { this.reload(); }
  aboutToDisappear(): void { this.generation++; }
  async reload(): Promise<void> {
    const stamp = ++this.generation;
    try {
      const result = await this.client!.memory<Note[]>(this.sid, 'list', {'query':this.query,'deleted':this.deleted});
      if (stamp !== this.generation) return;
      this.records = result;
      this.error = '';
    } catch (_) { if (stamp === this.generation) this.error = '记忆同步失败，请刷新'; }
  }
  edit(item?: Note): void {
    this.original = item;
    this.title = item?.title ?? '';
    this.content = item?.text ?? '';
    this.scope = item?.scope ?? 'session';
    this.editing = true;
    this.error = '';
  }
  ref(note: Note): NoteRef {
    return {id:note.id, revision:note.revision};
  }
  async mutate(op: string, item?: Note): Promise<void> {
    if (this.busy) return;
    const args: Record<string, Parameter> = {'scope':item?.scope ?? this.scope};
    if (item) args['previous'] = this.ref(item);
    if (op === 'save') {
      args['title'] = this.title.trim();
      args['text'] = this.content.trim();
    } else {
      try {
        const choice = await this.getUIContext().getPromptAction().showDialog({
          title:op === 'remove' ? '移入回收站？' : '恢复到上一个版本？',message:item!.title,
          buttons:[{text:'取消',color:'#78859D'},{text:'确认',color:'#5269DC'}]
        });
        if (choice.index !== 1) return;
      } catch (_) { return; }
    }
    this.busy = true;
    try {
      const changed = await this.client!.memory<Note>(this.sid, op, args);
      this.selected = this.selected.filter((n:Note) => n.id !== changed.id);
      this.onChanged?.();
      this.editing = false;
      await this.reload();
    } catch (_) { this.error = '未能保存，请检查权限、内容和当前版本'; }
    finally { this.busy = false; }
  }
  included(item: Note): boolean {
    return this.selected.some((n:Note) => n.id === item.id && n.revision === item.revision);
  }
  toggle(item: Note): void {
    const next = this.selected.filter((n:Note) => n.id !== item.id);
    if (!this.included(item)) {
      if (next.length >= 12) { this.error = '最多引用 12 条记忆'; return; }
      next.push(item);
    }
    this.selected = next;
    this.onChanged?.();
  }
  shared(): boolean {
    return this.role === 'maintainer' || this.role === 'admin';
  }
  @Builder
  form() {
    Column({space:12}) {
      Text(this.original ? '编辑记忆' : '新建记忆').fontSize(19).fontWeight(FontWeight.Bold)
      Row({space:6}) {
        ForEach(this.shared() ? ['session','project','host'] : ['session'], (scope:string) => {
          Button(scopeName(scope)).fontSize(14).layoutWeight(1)
            .fontColor(this.scope === scope ? $r('app.color.on_accent') : $r('app.color.tint'))
            .backgroundColor(this.scope === scope ? $r('app.color.accent') : $r('app.color.field'))
            .enabled(this.original === undefined).onClick(() => { this.scope = scope; })
        })
      }.width('100%')
      TextInput({text:this.title, placeholder:'标题'}).onChange((value:string) => { this.title = value; })
      TextArea({text:this.content,placeholder:'记录项目约定或个人偏好'}).height(180)
        .onChange((value:string) => { this.content = value; })
      Text('请勿保存密码、令牌或其他凭据。').fontColor($r('app.color.muted')).fontSize(13)
      Row({space:10}) {
        Button('取消').layoutWeight(1).fontColor($r('app.color.tint')).backgroundColor($r('app.color.field'))
          .onClick(() => { this.editing = false; })
        Button('保存').layoutWeight(1).fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.accent'))
          .enabled(this.title.trim().length > 0 && this.content.trim().length > 0 && !this.busy)
          .onClick(() => { this.mutate('save',this.original); })
      }
    }.padding(18).borderRadius(18).backgroundColor($r('app.color.surface')).width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder
  row(item: Note) {
    Column({space:8}) {
      Text(item.title).fontWeight(FontWeight.Bold).fontSize(18).fontColor($r('app.color.body'))
      Text(scopeName(item.scope) + '   ·   v' + item.revision.toString()).fontSize(13).fontColor($r('app.color.muted'))
      Text(item.text).fontSize(15).copyOption(CopyOptions.LocalDevice)
      if (!this.deleted) {
        Button(this.included(item) ? '取消引用' : '引用此版本').width('100%')
          .fontColor(this.included(item) ? $r('app.color.tint') : $r('app.color.on_accent'))
          .backgroundColor(this.included(item) ? $r('app.color.field') : $r('app.color.accent'))
          .onClick(() => { this.toggle(item); })
      }
      if (this.shared() || item.scope === 'session') {
        Row({space:4}) {
          if (!this.deleted) {
            Button('编辑').fontColor($r('app.color.tint')).backgroundColor(Color.Transparent).onClick(() => { this.edit(item); })
            Button('删除').fontColor($r('app.color.danger')).backgroundColor(Color.Transparent).onClick(() => { this.mutate('remove',item); })
          }
          if (item.revision > 1) {
            Button(this.deleted ? '还原' : '撤销').fontColor($r('app.color.tint')).backgroundColor(Color.Transparent)
              .onClick(() => { this.mutate('undo',item); })
          }
        }.enabled(!this.busy)
      }
    }.padding(16).borderRadius(18).backgroundColor($r('app.color.surface')).width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Scroll() {
      Column({space:12}) {
        if (this.error.length) { Text(this.error).fontColor($r('app.color.danger')) }
        if (this.editing) { this.form() }
        else {
          TextInput({text:this.query,placeholder:'搜索记忆'}).onChange((value:string) => { this.query = value; })
            .onSubmit(() => { this.reload(); })
          Row({space:6}) {
            Button('搜索').layoutWeight(1).onClick(() => { this.reload(); })
            Button('新建').layoutWeight(1).onClick(() => { this.edit(); })
            Button(this.deleted ? '可用' : '回收站').layoutWeight(1)
              .onClick(() => { this.deleted = !this.deleted; this.records = []; this.reload(); })
          }.width('100%')
          Text('仅将已选择的记忆版本发送到当前任务。').fontSize(14).fontColor($r('app.color.muted'))
          ForEach(this.records, (item: Note) => { this.row(item) })
        }
      }.width('100%')
    }.width('100%').height('100%')
  }
}
