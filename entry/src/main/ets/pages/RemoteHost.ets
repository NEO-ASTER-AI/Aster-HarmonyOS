import { http } from '@kit.NetworkKit';

export interface Session {
  id: string;
  title: string;
  agent: string;
  archived: boolean;
  project?: string;
}

export interface HostProject { id: string; title: string; agents: string[]; }

export interface SteeringReceipt { id: string; state: string; text: string; }

export interface QuestionOption { value: string; label: string; hint: string; }
export interface QuestionField {
  key: string; label: string; description: string; kind: string; required: boolean;
  free_text: boolean; options: QuestionOption[]; min: number | null; max: number | null; initial: string[];
}
export interface QuestionForm { message: string; fields: QuestionField[]; }
export interface AgentQuestion { id: string; agent: string; form: QuestionForm; state: string; }
export interface ReplyField { key: string; selection: string[]; extra: string; }
export interface PendingQuestion { item: AgentQuestion; task: string; session: string; }

export function pendingQuestion(history: Turn[], session: string): PendingQuestion | undefined {
  for (const turn of history) {
    if (turn.state !== 'running' || !turn.questions) continue;
    for (const item of turn.questions) {
      if (item.state === 'pending') return { item: item, task: turn.id, session: session };
    }
  }
  return undefined;
}

export function initialReplies(question: AgentQuestion): ReplyField[] {
  return question.form.fields.map((field: QuestionField): ReplyField => {
    const initial: ReplyField = { key: field.key, selection: field.initial.slice(), extra: '' };
    return initial;
  });
}

export function toggleChoice(field: QuestionField, row: ReplyField, option: string): ReplyField {
  let next: string[] = [];
  if (row.selection.includes(option)) next = row.selection.filter((entry: string) => entry !== option);
  else if (field.kind === 'multi') next = row.selection.concat([option]);
  else next = [option];
  return { key: field.key, selection: next, extra: '' };
}

function fits(field: QuestionField, input: number): boolean {
  return Number.isFinite(input) && (field.min === null || input >= field.min) &&
    (field.max === null || input <= field.max);
}

function validField(field: QuestionField, values: string[]): boolean {
  if (values.length === 0) return !field.required;
  if (values.length > 32 || (field.kind !== 'multi' && values.length > 1) ||
    values.some((text: string) => text.trim().length === 0)) return false;
  const first = values[0];
  if (field.kind === 'boolean') return first === 'true' || first === 'false';
  if (field.kind === 'text') return fits(field, Array.from(first).length);
  if (field.kind === 'integer') return /^[+-]?\d+$/.test(first) && Number.isSafeInteger(Number(first)) && fits(field, Number(first));
  if (field.kind === 'number') return /^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/.test(first) && fits(field, Number(first));
  if (field.kind !== 'multi' && field.kind !== 'select') return false;
  return fits(field,values.length) && values.every((value: string) =>
    field.free_text || field.options.some((opt: QuestionOption) => opt.value === value));
}

export function repliesValid(question: AgentQuestion, rows: ReplyField[]): boolean {
  if (question.state !== 'pending' || question.form.fields.length !== rows.length) return false;
  return question.form.fields.every((field: QuestionField, index: number) =>
    rows[index].key === field.key && validField(field,rows[index].selection));
}

interface FormResponse {
  method: string; session: string; task: string; id: string; action: string; values: Record<string,string[]>;
}

export interface PlanStep { text: string; state: string; priority: string | null; }
export interface ToolActivity {
  id: string; kind: string; name: string | null; state: string; started: number | null; updated: number;
}
export interface TurnProgress { plan: PlanStep[]; tools: ToolActivity[]; more_steps: boolean; more_tools: boolean; }
export interface FocusEntry { text: string; state: string; }

export function turnState(turn: Turn): string {
  if (turn.state !== 'running') return turn.state;
  if (turn.questions?.some((q: AgentQuestion) => q.state === 'pending')) return 'question';
  const decided = turn.decision !== null && turn.decision !== undefined;
  return turn.approval && !decided ? 'approval' : turn.state;
}
export function progressSummary(data: TurnProgress): string {
  const parts: string[] = [];
  if (data.plan.length) {
    const done = data.plan.filter((item:PlanStep) => item.state === 'completed').length;
    parts.push('计划  ' + done + ' / ' + data.plan.length + (data.more_steps ? '+' : ''));
  }
  if (data.tools.length) parts.push('工具  ' + data.tools.length + (data.more_tools ? '+' : ''));
  return parts.join('    ·    ');
}
export function toolLabel(kind: string): string {
  switch (kind) {
    case 'read': return '读取文件';
    case 'exec': return '执行命令';
    case 'edit': return '修改文件';
    case 'search': return '搜索';
    case 'fetch': return '获取资源';
    case 'mcp': return 'MCP 工具';
    case 'agent': return '协作任务';
    case 'plan': return '更新计划';
    default: return '工具调用';
  }
}
export function progressFocus(data: TurnProgress): FocusEntry | undefined {
  for (const state of ['failed', 'running', 'declined', 'unconfirmed', 'pending', 'cancelled']) {
    const step = data.plan.find((row: PlanStep) => row.state === state);
    if (step) return { text:step.text, state:state };
    for (let i=data.tools.length-1; i>=0; i--) {
      const tool = data.tools[i];
      if (tool.state === state) return { text:toolLabel(tool.kind), state:state };
    }
  }
  return undefined;
}

export interface Turn {
  progress?: TurnProgress;
  questions?: AgentQuestion[];
  steerable?: boolean;
  steering?: SteeringReceipt[];
  id: string;
  prompt: string;
  output: string;
  state: string;
  error: string | null;
  approval: string | null;
  approval_details: string | null;
  decision?: boolean | null;
  files?: AttachmentInfo[];
  memories?: NoteRef[];
}

export interface Capabilities {
  files: boolean; write_files: boolean; git: boolean; git_write: boolean; worktrees: boolean; terminal: boolean;
}
export interface AgentRuntime {
  revision: number; enabled: boolean; concurrency: number | null; workers: number;
  sessions: number; queued: number; active: string[]; cancelling: number; approvals: number;
}
export interface AgentProfile {
  name: string; protocol: string; discovered: boolean; model?: string; provider?: string; runtime?: AgentRuntime;
}
interface AgentCommand {
  op: string; concurrency?: number | null; active?: string[];
}
interface AgentRequest {
  method: string; agent: string; revision: number; action: AgentCommand;
}
export interface HostStatus {
  agent_details?: AgentProfile[];
  projects?: HostProject[];
  project_registration?: boolean;
  managed_project_access?: boolean;
  project_access?: Record<string, Capabilities>;
  configured_projects?: string[];
  agents: string[]; role: string; cursor: number; access: Record<string, Capabilities>;
}
export function projectAgents(info: HostStatus | undefined, id: string): string[] {
  if (!info) return [];
  if (!id.length) return info.agents;
  return info.projects?.find((project: HostProject) => project.id === id)?.agents ?? [];
}
export function workspaceAvailable(info: HostStatus, session: Session): boolean {
  if (!session.project) return true;
  if (!info.projects) return false;
  return projectAgents(info, session.project).includes(session.agent);
}
export function sessionAccess(info: HostStatus | undefined, session: Session): Capabilities | undefined {
  if (!info) return undefined;
  const agent = info.access?.[session.agent];
  const project = session.project;
  if (!project) return agent;
  const configured = info.configured_projects !== undefined ?
    info.configured_projects.includes(project) : info.managed_project_access === true;
  if (!workspaceAvailable(info, session)) return undefined;
  if (!configured) return agent;
  return info.project_access?.[project];
}
export function agentProfiles(info: HostStatus): AgentProfile[] {
  if (info.agent_details && info.agent_details.length > 0) return info.agent_details;
  return info.agents.map((name: string): AgentProfile => {
    const item: AgentProfile = { name: name, protocol: '', discovered: false };
    return item;
  });
}

export function agentLabel(s: AgentRuntime): string {
  if (s.cancelling > 0) return 'cancelling';
  if (!s.enabled) return s.active.length > 0 ? '等待收尾' : 'paused_run';
  if (s.approvals > 0) return 'pending';
  if (s.active.length > 0) return 'running';
  return s.queued > 0 ? 'queued' : 'ready';
}

export function mayControl(role: string): boolean {
  return role === 'admin' || role === 'maintainer';
}

export interface BoardCard {
  session: Session; preview: string; pending: number; queued: number; state: string;
  turns: number; paused: boolean; origin: string; updated: number;
  pinned?: boolean; questions?: number; question_run?: string; artifacts?: number;
}
export interface NoteRef { id: string; revision: number; }
export interface Note extends NoteRef {
  title: string; text: string; scope: string; deleted: boolean;
}
export interface Download { base64: string; sha256: string; }
export interface FileInput extends Download { name: string; }
export interface AttachmentInfo { name: string; mime: string; sha256: string; bytes: number; }
export interface FileMatch { path: string; line: number | null; preview: string; }
export interface Matches { items: FileMatch[]; truncated: boolean; }
export interface Screen { id: string; rows: number; cols: number; lines: string[]; after: number; cursor?: number[] | null; }
export interface TerminalNotice { id: string; }
export interface Totals {
  turns: number; input: number; cached: number; output: number; cost_usd: number | null;
}
export interface Usage extends Totals { agent: string; provider: string; model: string; }
export interface UsageDay extends Totals { date: string; }
export interface UsageReport { rows: Usage[]; timeline: UsageDay[]; days: number; session: string | null; }
export function sumUsage(rows: Usage[]): Totals {
  let input = 0;
  let output = 0;
  let cached = 0;
  let turns = 0;
  let full = rows.length > 0;
  let cost = 0;
  for (const row of rows) {
    input += row.input;
    output += row.output;
    cached += row.cached;
    turns += row.turns;
    if (row.cost_usd === null || row.cost_usd === undefined) full = false;
    else cost += row.cost_usd;
  }
  return { input: input, output: output, cached: cached, turns: turns, cost_usd: full ? cost : null };
}

export interface Notice {
  session: string; title: string; kind: string; seq: number; seen: boolean;
  waiting?: boolean;
  created: number; reference?: string; version?: number;
}
export function noticeWaiting(notice: Notice): boolean {
  if (notice.waiting === true) return true;
  if (notice.waiting === false) return false;
  return notice.kind === 'PermissionRequested' || notice.kind === 'AgentQuestion' ||
    notice.kind === 'WorkflowQuestion';
}
export function noticeCategory(notice: Notice): string {
  if (noticeWaiting(notice)) return '待办';
  if (notice.kind.endsWith('Failed') || notice.kind === 'TaskInterrupted') return '异常';
  return '其他';
}
export interface WorkflowRun {
  id: string; name: string; session: string; node: string | null; state: string; paused: boolean;
  question: string | null; output: string; error: string | null;
}
export interface WorkflowStep { node: string; state: string; created: number; }
export interface RunDetail { run: WorkflowRun; steps: WorkflowStep[]; }
export interface ArtifactVersion { id: string; version: number; title: string; format: string; }
export interface Annotation {
  id: string; author: string; anchor: string; body: string; resolved: boolean;
}
export interface Revision { artifact: ArtifactVersion; content: string; comments: Annotation[]; }
interface Compose {
  method: string; session: string; id: string; prompt: string; files: FileInput[]; memories: NoteRef[];
}
interface GitChange { operation: string; path?: string; message?: string; branch?: string; }
export type Parameter = string | number | boolean | NoteRef | GitChange;

export interface Approval { id:string; kind:string; state:string; details:string; }
export interface Entry { name:string; directory:boolean; }
export interface Credential { token:string; fingerprint:string; }
interface Operation {
  method:string;
  session?:string;
  action:Record<string, Parameter>;
}
export interface EventInfo { seq: number; kind:string; text:string; }
interface Result<T> { data: T; }

export class RemoteHost {
  projectFilter: string = '';
  private origin: string;
  private token: string;
  private files: string;
  private pin: string;
  constructor(origin: string, token: string, files: string, pin: string) {
    this.origin = origin;
    this.token = token;
    this.files = files;
    this.pin = pin;
    if (!/^https:\/\/[a-zA-Z0-9.-]+(:[0-9]+)?$/.test(origin)) {
      throw new Error('Enter an HTTPS origin');
    }
  }

  async call<T>(method: string, args: Record<string, string | number | boolean> = {}): Promise<T> {
    args['method'] = method;
    return this.post<T>(JSON.stringify(args), false);
  }

  async controlAgent(profile: AgentProfile, op: string, limit: number | null = null): Promise<void> {
    const state = profile.runtime;
    if (!state) throw new Error('该主机不支持调度控制');
    const action: AgentCommand = { op: op };
    if (op === 'limit') {
      if (limit !== null && (!Number.isInteger(limit) || limit < 1 || limit > state.workers))
        throw new Error('并发上限超出范围');
      action.concurrency = limit;
    } else if (op === 'stop' || op === 'restart') {
      action.active = state.active.slice();
    } else if (op !== 'drain' && op !== 'resume') {
      throw new Error('未知调度操作');
    }
    const body: AgentRequest = { method: 'control_agent', agent: profile.name,
      revision: state.revision, action: action };
    await this.post<void>(JSON.stringify(body), false);
  }

  async answerQuestion(target: PendingQuestion, action: string, rows: ReplyField[]): Promise<void> {
    const values: Record<string,string[]> = {};
    if (action === 'accept') {
      if (!repliesValid(target.item, rows)) throw new Error('请检查回答');
      for (const row of rows) {
        if (row.key === '__proto__') throw new Error('不支持的字段');
        if (row.selection.length) values[row.key] = row.selection.slice();
      }
    } else if (action !== 'decline' && action !== 'cancel') {
      throw new Error('未知回应');
    }
    const body: FormResponse = { method: 'answer_question', session: target.session, task: target.task,
      id: target.item.id, action: action, values: values };
    await this.post<void>(JSON.stringify(body), false);
  }

  async steer(session: string, task: string, id: string, text: string): Promise<void> {
    await this.call<void>('steer', {'session':session, 'task':task, 'id':id, 'text':text});
  }

  async compose(session: string, id: string, prompt: string, files: FileInput[], notes: NoteRef[]): Promise<Turn> {
    const body: Compose = {method: 'compose', session: session, id: id, prompt: prompt, files: files, memories: notes};
    return this.post<Turn>(JSON.stringify(body), false);
  }

  async memory<T>(session: string, op: string, args: Record<string, Parameter> = {}): Promise<T> {
    args['op'] = op;
    const body: Operation = {method: 'memory', session: session, action: args};
    return this.post<T>(JSON.stringify(body), false);
  }

  async operation<T>(method: string, op: string, args: Record<string, Parameter> = {}): Promise<T> {
    args['op'] = op;
    const body: Operation = { method: method, action: args };
    return this.post<T>(JSON.stringify(body), false);
  }

  async report(days: number, session: string): Promise<UsageReport> {
    const args: Record<string, string | number | boolean> = {};
    if (session.length) args['session'] = session;
    if (days === 0) {
      const rows = await this.call<Usage[]>('usage', args);
      return { rows: rows, timeline: [], days: days, session: session || null };
    }
    args['days'] = days;
    const result = await this.call<UsageReport>('usage_report', args);
    if (result.days !== days || (result.session ?? '') !== session) throw new Error('Unexpected report');
    return result;
  }

  async revision(id: string, version: number): Promise<Revision> {
    const args: Record<string, Parameter> = { 'id': id };
    if (version > 0) args['version'] = version;
    const value = await this.operation<Revision>('artifact', 'read', args);
    if (value.artifact.id !== id || (version > 0 && value.artifact.version !== version)) {
      throw new Error('Unexpected revision');
    }
    return value;
  }

  async gitChange(session: string, op: string, value: string): Promise<Approval> {
    const change: GitChange = { operation: op };
    if (op === 'commit') change.message = value;
    else if (op === 'stage' || op === 'unstage') change.path = value;
    else change.branch = value;
    return this.workspace<Approval>(session, 'git_write', {'change': change});
  }

  async workspace<T>(session:string, op:string, args: Record<string, Parameter> = {}):Promise<T> {
    args['op'] = op;
    const body:Operation={ method:'workspace', session:session, action:args };
    return this.post<T>(JSON.stringify(body),false);
  }

  async enroll(id:string, code:string, name:string):Promise<Credential> {
    if(!/^[0-9]{6}$/.test(code) || !/^[0-9a-f-]{36}$/.test(id) || !name.trim().length) {
      throw new Error('请检查配对信息');
    }
    const body:Record<string,string>={'id':id,'code':code,'name':name};
    return this.post<Credential>(JSON.stringify(body),true);
  }

  private async post<T>(body:string, pairing:boolean):Promise<T> {
    const request = http.createHttp();
    const headers: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    if (!pairing) headers['Authorization']='Bearer ' + this.token;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: headers,
      extraData: body,
      expectDataType: http.HttpDataType.STRING,
      maxRedirects: 0,
      connectTimeout: 8000,
      readTimeout: 15000,
      usingCache: false
    };
    if (this.pin.length > 0) {
      options.caPath = this.files + '/inner.pem';
      options.clientCert = {
        certPath: this.files + '/device.pem', keyPath: this.files + '/device.key'
      };
      options.certificatePinning = { publicKeyHash: this.pin, hashAlgorithm: 'SHA-256' };
    }
    try {
      const response = await request.request(this.origin + (pairing ? '/v1/pair' : '/v1/call'), options);
      if (response.responseCode !== 200) {
        throw new Error('HTTP ' + response.responseCode);
      }
      return (JSON.parse(response.result as string) as Result<T>).data;
    } catch (e) {
      const message = (e as Error).message;
      if (/^HTTP [0-9]{3}$/.test(message)) throw new Error(message);
      throw new Error('主机请求未完成或返回格式有误');
    } finally {
      request.destroy();
    }
  }
}
