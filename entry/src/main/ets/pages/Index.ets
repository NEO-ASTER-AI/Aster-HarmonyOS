import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { RemoteHost, Session, HostStatus, Turn, EventInfo } from './RemoteHost';

@Entry
@Component
struct Index {
  @State origin: string = '';
  @State token: string = '';
  @State pin: string = '';
  @State error: string = '';
  @State connected: boolean = false;
  @State sessions: Session[] = [];
  @State agents: string[] = [];
  @State agent: string = '';
  @State title: string = '';
  @State selected: string = '';
  @State turns: Turn[] = [];
  @State draft: string = '';
  private client?: RemoteHost;
  private generation: number = 0;
  private cursor: number = 0;
  private request: string = util.generateRandomUUID(true).toLowerCase();

  async connect(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const client = new RemoteHost(this.origin, this.token, context.filesDir, this.pin);
      const status = await client.call<HostStatus>('status');
      this.sessions = await client.call<Session[]>('sessions');
      this.client = client;
      this.agents = status.agents;
      this.agent = this.agents[0];
      this.connected = true;
      this.token = '';
      this.error = '';
    } catch (e) {
      this.error = (e as Error).message;
    }
  }

  async create(): Promise<void> {
    const client = this.client;
    if (!client || this.title.trim().length === 0) return;
    try {
      const item = await client.call<Session>('create', { title: this.title, agent: this.agent });
      this.sessions = [item].concat(this.sessions);
      this.title = '';
      this.open(item.id);
    } catch (e) {
      this.error = (e as Error).message;
    }
  }

  open(id: string): void {
    this.generation++;
    this.cursor = 0;
    this.selected = id;
    this.turns = [];
    this.draft = '';
    this.error = '';
    if (id.length > 0) this.poll(this.generation);
  }

  onPageHide(): void { this.generation++; }
  onPageShow(): void {
    if (this.selected.length > 0) this.poll(++this.generation);
  }

  async poll(version: number): Promise<void> {
    const client = this.client;
    if (!client || this.generation !== version) return;
    const session = this.selected;
    let delay = 100;
    try {
      const items = await client.call<Turn[]>('history', { session: session });
      if (this.generation !== version) return;
      this.turns = items;
      const events = await client.call<EventInfo[]>('events', {
        session: session, after: this.cursor, wait_ms: 5000
      });
      if (this.generation === version && events.length > 0) this.cursor = events[events.length - 1].seq;
    } catch (e) {
      this.error = (e as Error).message;
      delay = 3000;
    }
    if (this.generation === version) setTimeout(() => { this.poll(version); }, delay);
  }

  async act(method: string, values: Record<string, string | boolean>): Promise<void> {
    const client = this.client;
    if (!client) return;
    try {
      await client.call<Object>(method, values);
      if (method === 'submit' && values['id'] === this.request) this.draft = '';
      this.error = '';
    } catch (e) {
      this.error = (e as Error).message;
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Text('Aster').fontSize(28).fontWeight(FontWeight.Bold)
        if (this.error.length > 0) { Text(this.error).fontColor(Color.Red) }
        if (!this.connected) {
          TextInput({ placeholder: 'HTTPS origin', text: this.origin }).onChange((v: string) => { this.origin = v; })
          TextInput({ placeholder: 'Server token', text: this.token }).type(InputType.Password)
            .onChange((v: string) => { this.token = v; })
          TextInput({ placeholder: 'Server public key pin for relay', text: this.pin })
            .onChange((v: string) => { this.pin = v; })
          Button('Connect').onClick(() => { this.connect(); })
        } else if (this.selected.length === 0) {
          Button('Disconnect').onClick(() => {
            this.client = undefined;
            this.connected = false;
            this.sessions = [];
          })
          ForEach(this.agents, (name: string) => {
            Radio({ value: name, group: 'agent' }).checked(this.agent === name)
              .onChange((checked: boolean) => { if (checked) this.agent = name; })
            Text(name)
          })
          TextInput({ placeholder: 'Session title', text: this.title }).onChange((v: string) => { this.title = v; })
          Button('New session').onClick(() => { this.create(); })
          ForEach(this.sessions, (item: Session) => {
            if (!item.archived) { Button(item.title).onClick(() => { this.open(item.id); }) }
          }, (item: Session) => item.id)
        } else {
          Button('Sessions').onClick(() => { this.open(''); })
          ForEach(this.turns, (turn: Turn) => {
            Text(turn.prompt).fontWeight(FontWeight.Bold)
            Text(turn.state).fontSize(12)
            Text(turn.output).copyOption(CopyOptions.LocalDevice)
            if (turn.error) { Text(turn.error).fontColor(Color.Red) }
            if (turn.state === 'queued' || turn.state === 'running') {
              Button('Stop').onClick(() => { this.act('cancel', { id: turn.id }); })
            }
            if (turn.approval && turn.approval_details) {
              Text(turn.approval_details)
              Button('Deny').onClick(() => { this.act('decide', { id: turn.approval!, allow: false }); })
              Button('Allow once').onClick(() => { this.act('decide', { id: turn.approval!, allow: true }); })
            }
          })
          TextInput({ placeholder: 'Message', text: this.draft }).onChange((v: string) => {
            this.draft = v;
            this.request = util.generateRandomUUID(true).toLowerCase();
          })
          Button('Send').enabled(this.draft.trim().length > 0).onClick(() => {
            this.act('submit', { session: this.selected, prompt: this.draft, id: this.request });
          })
        }
      }.width('100%').padding(20)
    }.height('100%')
  }
}
