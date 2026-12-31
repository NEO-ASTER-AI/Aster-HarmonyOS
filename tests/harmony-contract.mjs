// Run the actual transport code against a private loopback Server. Node substitutes
// for NetworkKit only. This checks wire behavior, not ArkUI, TLS or device APIs.
import { stripTypeScriptTypes } from 'node:module'
import { spawn, execFileSync } from 'node:child_process'
import { readFile, mkdir, mkdtemp, writeFile, rm } from 'node:fs/promises'
import { createServer } from 'node:net'
import { once } from 'node:events'
import { randomUUID, createHash } from 'node:crypto'
import { setTimeout as delay } from 'node:timers/promises'
import { resolve } from 'node:path'
import { tmpdir } from 'node:os'
import assert from 'node:assert/strict'

const pages = 'entry/src/main/ets/pages/'
const raw = await readFile(pages+'RemoteHost.ets','utf8')
const pairing = stripTypeScriptTypes(await readFile(pages+'Pairing.ets','utf8'))
const { parseInvitation } = await import('data:text/javascript;base64,' + Buffer.from(pairing).toString('base64'))
globalThis.AppStorage = { values:new Map(), setOrCreate(key,value) { this.values.set(key,value) } }
const ability = stripTypeScriptTypes((await readFile('entry/src/main/ets/entryability/EntryAbility.ets','utf8'))
  .replace("import { UIAbility, Want } from '@kit.AbilityKit';", 'const UIAbility = class {};')
  .replace("import { hilog } from '@kit.PerformanceAnalysisKit';", 'const hilog = { error() {} };')
  .replace("import { window } from '@kit.ArkUI';", ''))
const { default:EntryAbility } = await import('data:text/javascript;base64,' + Buffer.from(ability).toString('base64'))
const source = stripTypeScriptTypes(raw.replace("import { http } from '@kit.NetworkKit';","const http = globalThis.networkKit;"))
const probe = createServer().listen(0,'127.0.0.1')
await once(probe,'listening')
const address = '127.0.0.1:' + probe.address().port
probe.close()
await once(probe,'close')
globalThis.networkKit = {
  RequestMethod: { POST:'POST' }, HttpDataType: { STRING:'STRING' },
  createHttp() {
    return {
      destroy() {},
      async request(url, options) {
        const origin = new URL(url)
        assert.equal(origin.origin,'https://' + address)
        assert.equal(options.maxRedirects,0)
        if (origin.pathname === '/v1/pair') assert.equal(options.header.Authorization,undefined)
        const response = await fetch('http://' + address + origin.pathname, {
          method: options.method, headers: options.header, body: options.extraData,
          redirect: 'error', signal: AbortSignal.timeout(3000)
        })
        return {responseCode:response.status,result:await response.text()}
      }
    }
  }
}
const { RemoteHost, sumUsage, agentProfiles, agentLabel, mayControl, projectAgents, workspaceAvailable, sessionAccess, noticeWaiting, noticeCategory, pendingQuestion, initialReplies, toggleChoice, repliesValid, progressSummary, progressFocus, toolLabel, turnState } = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'))
const cwd = await mkdtemp(tmpdir()+'/aster-mobile-')
const program = resolve('target',process.env.PROFILE || 'debug','aster-server')
const token = randomUUID()
const origin = 'https://' + address
const host = new RemoteHost(origin,token,'','')
const serverConfig = `listen="${address}"
database="data.sqlite"
parallel=2
managed_project_access=true
allow_project_registration=true
[agents.local]
program="/bin/cat"
cwd="${cwd}"
timeout_secs=10
protocol="text"
[agents.steering]
program=${JSON.stringify(execFileSync('python3',['-c','import sys;print(sys.executable)'],{encoding:'utf8'}).trim())}
args=["${resolve('tests/acp_steering.py')}"]
protocol="acp"
cwd="${cwd}"
timeout_secs=15
[agents.writer]
program=${JSON.stringify(execFileSync('python3',['-c','import sys;print(sys.executable)'],{encoding:'utf8'}).trim())}
args=["${resolve('tests/acp_questions.py')}"]
protocol="acp"
cwd="${cwd}"
timeout_secs=15
[agents.structured]
program=${JSON.stringify(execFileSync('python3',['-c','import sys;print(sys.executable)'],{encoding:'utf8'}).trim())}
args=["${resolve('tests/agent_events.py')}","claude"]
protocol="claude"
cwd="${cwd}"
provider="fixture"
env={TEST_CONFIG="configured"}
timeout_secs=10
[access.local]
read_files=true
write_files=true
git=true
git_write=true
shell="/bin/sh"
[projects.review]
title="Review"
cwd="${cwd}/review"
agents=["local","writer"]
`
await mkdir(cwd+'/review')
await writeFile(cwd+'/review/note.txt','scoped')
await mkdir(cwd+'/managed')
await writeFile(cwd+'/managed/note.txt','managed')
await writeFile(cwd+'/host.toml',serverConfig)
await writeFile(cwd+'/note.txt','before')
execFileSync('git',['init','-q'],{cwd})
const server = spawn(program,['host.toml'],{cwd,env:{...process.env,ASTER_TOKEN:token},stdio:'ignore'})
try {
  for (let i=0; i<80; i++) {
    if (server.exitCode !== null) throw new Error('test host exited during setup, status '+server.exitCode)
    try { await host.call('status'); break } catch { await delay(40) }
  }
  assert.throws(()=>new RemoteHost('http://example.org',token,'',''))
  const invite = await host.call('invite',{role:'maintainer'})
  const link = 'aster://pair?id='+invite.id+'&code='+invite.code+'&host='+encodeURIComponent(origin)
  const entry = new EntryAbility()
  entry.onCreate({uri:link})
  assert.equal(AppStorage.values.get('asterInvitation'),link)
  entry.onNewWant({uri:'https://example.org'})
  assert.equal(AppStorage.values.get('asterInvitation'),link)
  const parsed = parseInvitation(link,'','','')
  assert.deepEqual(parsed,{id:invite.id,code:invite.code,origin})
  assert.deepEqual(parseInvitation('',origin,invite.id,invite.code),parsed)
  for (const bad of [link+'&code=123456', link+'#fragment',link+'&user=other',link.replace('https','http'),
      link.replace('id=', 'id=x'),link.replace('code=', 'code=0'), link.replace('host=', 'host=evil%40'),
      link+'%2Fprivate', link+'%', 'https://pair?id=123']) assert.throws(()=>parseInvitation(bad,origin,'',''))
  const key = await host.enroll(parsed.id,parsed.code,'contract')
  const phone = new RemoteHost(origin,key.token,'','')
  await assert.rejects(phone.call('status'),/401/)
  await host.call('authorize_device',{id:key.id,fingerprint:key.fingerprint})
  assert.equal((await phone.call('status')).role,'maintainer')
  assert.equal((await host.call('register_project',{id:'managed',title:'Managed',root:cwd+'/managed',agents:['local']})).id,'managed')
  const {id:session} = await phone.call('create',{title:'移动端',agent:'local'})
  const status = await phone.call('status')
  const adminStatus = await host.call('status')
  assert.ok(status.access.local.write_files && status.access.local.terminal && status.access.local.git_write)
  assert.equal(status.managed_project_access,false)
  assert.equal(adminStatus.managed_project_access,true)
  assert.deepEqual(status.configured_projects,[])
  assert.deepEqual(adminStatus.configured_projects,[])
  assert.ok(status.project_access.review && status.project_access.managed)
  assert.ok(adminStatus.project_access.review && adminStatus.project_access.managed)
  const noAccess = {
    files:false,write_files:false,git:false,git_updates:false,git_write:false,
    worktrees:false,worktree_sessions:false,terminal:false,terminal_snapshots:false
  }
  assert.deepEqual(status.project_access.review,noAccess)
  assert.deepEqual(adminStatus.project_access.review,noAccess)
  assert.notDeepEqual(status.project_access.review,status.access.local)
  assert.equal(status.access.writer,undefined)
  assert.equal((await phone.call('board'))[0].session.id, session)
  assert.deepEqual(projectAgents(status,'review'),['local','writer'])
  assert.deepEqual(projectAgents(status,'missing'),[])
  assert.deepEqual(projectAgents(status,''),status.agents)
  const scoped = await phone.call('create',{title:'项目会话',agent:'local',project:'review'})
  assert.equal(scoped.project,'review')
  assert.equal(workspaceAvailable(status,scoped),true)
  assert.deepEqual(sessionAccess(status,scoped),status.access.local)
  const removedAgent = {...status, projects: status.projects.map(p => p.id === 'review' ? {...p, agents:['writer']} : p)}
  assert.equal(workspaceAvailable(removedAgent,scoped),false)
  assert.equal(sessionAccess(removedAgent,scoped),undefined)
  assert.deepEqual(sessionAccess(status,{...scoped, project:undefined}),status.access.local)
  const staleStatus = {...status, projects:undefined}
  assert.equal(workspaceAvailable(staleStatus,scoped),false)
  assert.equal(sessionAccess(staleStatus,scoped),undefined)
  assert.equal(workspaceAvailable(staleStatus,{...scoped, project:undefined}),true)
  assert.deepEqual(sessionAccess(staleStatus,{...scoped, project:undefined}),status.access.local)
  assert.equal(await phone.call('workspace',{session:scoped.id,action:{op:'read',path:'note.txt'}}),'scoped')
  await assert.rejects(phone.call('branch',{session:scoped.id,agent:'steering',title:'不可用',kind:'side'}),/400/)
  const managed = await phone.call('create',{title:'托管项目会话',agent:'local',project:'managed'})
  assert.equal(managed.project,'managed')
  assert.equal(await phone.call('workspace',{session:managed.id,action:{op:'read',path:'note.txt'}}),'managed')
  assert.deepEqual(sessionAccess(status,managed),status.access.local)
  const oldStatus = {...status, projects:undefined, project_access:undefined, managed_project_access:undefined, configured_projects:undefined}
  assert.equal(workspaceAvailable(oldStatus,managed),false)
  assert.equal(sessionAccess(oldStatus,managed),undefined)
  assert.deepEqual(sessionAccess(oldStatus,{...scoped, project:undefined}),status.access.local)
  const legacyStatus = {agents:status.agents,role:status.role,cursor:status.cursor,access:status.access}
  assert.equal(workspaceAvailable(legacyStatus,managed),false)
  assert.equal(sessionAccess(legacyStatus,managed),undefined)
  assert.deepEqual(sessionAccess(legacyStatus,{...scoped, project:undefined}),status.access.local)
  await host.call('set_project_access',{project:'managed',access:{read_files:true,write_files:false,git_read:false,git_write:false,terminal:false}})
  const scopedStatus = await phone.call('status')
  const adminScopedStatus = await host.call('status')
  assert.deepEqual(scopedStatus.configured_projects,['managed'])
  assert.deepEqual(adminScopedStatus.configured_projects,['managed'])
  assert.equal(scopedStatus.managed_project_access,false)
  assert.equal(adminScopedStatus.managed_project_access,true)
  assert.deepEqual(scopedStatus.project_access.managed,{
    files:true,write_files:false,git:false,git_updates:false,git_write:false,
    worktrees:false,worktree_sessions:false,terminal:false,terminal_snapshots:false
  })
  assert.deepEqual(sessionAccess(scopedStatus,managed),scopedStatus.project_access.managed)
  assert.deepEqual(sessionAccess(adminScopedStatus,managed),adminScopedStatus.project_access.managed)
  const compatStatus = {...adminScopedStatus, configured_projects: undefined}
  assert.deepEqual(sessionAccess(compatStatus,managed),adminScopedStatus.project_access.managed)
  const missingOverride = {...adminScopedStatus, project_access:{}}
  assert.deepEqual(missingOverride.configured_projects,['managed'])
  assert.equal(workspaceAvailable(missingOverride,managed),true)
  assert.equal(sessionAccess(missingOverride,managed),undefined)
  assert.equal(sessionAccess({...missingOverride, configured_projects:undefined},managed),undefined)
  assert.equal(sessionAccess({...scopedStatus, project_access:{}},managed),undefined)
  assert.deepEqual(sessionAccess(scopedStatus,scoped),scopedStatus.access.local)
  assert.deepEqual(sessionAccess(adminScopedStatus,scoped),adminScopedStatus.access.local)
  assert.equal(await phone.call('workspace',{session:managed.id,action:{op:'read',path:'note.txt'}}),'managed')
  await assert.rejects(phone.call('workspace',{session:managed.id,action:{op:'write',path:'note.txt',expected:'managed',content:'changed'}}),/400/)
  assert.equal(await readFile(cwd+'/managed/note.txt','utf8'),'managed')
  const local = async () => agentProfiles(await phone.call('status')).find(p=>p.name==='local')
  const firstView = await local()
  assert.equal(agentLabel(firstView.runtime),'ready')
  assert.equal(mayControl(status.role),true)
  assert.equal(mayControl('reviewer'),false)
  assert.equal(agentProfiles({agents:['legacy']})[0].runtime,undefined)
  const legacyTurn = {id:'legacy',prompt:'',output:'',state:'running',error:null,approval:'approval',approval_details:'Allow'}
  assert.equal(turnState(legacyTurn),'approval')
  assert.equal(turnState({...legacyTurn,decision:null}),'approval')
  assert.equal(turnState({...legacyTurn,decision:true}),'running')
  assert.equal(turnState({...legacyTurn,decision:false}),'running')
  await assert.rejects(phone.controlAgent({name:'legacy'},'drain'))
  await phone.controlAgent(firstView,'drain')
  assert.equal(agentLabel((await local()).runtime),'paused_run')
  await assert.rejects(phone.controlAgent(firstView,'restart'),/400/)
  await assert.rejects(phone.controlAgent(await local(),'limit',3))
  await phone.controlAgent(await local(),'limit',1)
  assert.equal((await local()).runtime.concurrency,1)
  await phone.controlAgent(await local(),'limit')
  assert.equal((await local()).runtime.concurrency,null)
  await phone.controlAgent(await local(),'resume')
  await phone.controlAgent(await local(),'stop')
  const stopped = await local()
  assert.equal(stopped.runtime.enabled,false)
  await phone.controlAgent(stopped,'restart')
  assert.equal((await local()).runtime.revision,6)
  const events = await phone.call('events',{after:status.cursor,wait_ms:0})
  assert.equal(events.filter(e=>e.kind==='AgentControlChanged' && e.session==='').length,6)
  await host.call('device_role',{id:key.id,role:'viewer'})
  assert.equal(mayControl((await phone.call('status')).role),false)
  await assert.rejects(phone.controlAgent(await local(),'drain'),/403/)
  await host.call('device_role',{id:key.id,role:'maintainer'})
  assert.equal((await local()).runtime.enabled,true)
  assert.equal((await phone.workspace(session,'read',{path:'note.txt'})),'before')
  const note = await phone.memory(session,'save',{scope:'project',title:'测试约定',text:'Write tests first.'})
  assert.equal((await phone.memory(session,'list',{query:'测试'}))[0].id, note.id)
  const file = await phone.workspace(session,'download',{path:'note.txt'})
  assert.equal(file.sha256, createHash('sha256').update('before').digest('hex'))
  const task = randomUUID()
  const reference = {id:note.id,revision:note.revision}
  const attachments = [{name:'note.txt',...file}]
  await assert.rejects(phone.compose(session,task,'Review', [{...attachments[0],sha256:'0'.repeat(64)}], [reference]))
  await phone.compose(session,task,'Review',attachments,[reference])
  await phone.compose(session,task,'Review',attachments,[reference])
  const next = await phone.memory(session,'save',{previous:reference,scope:'project',title:'测试约定',text:'New version'})
  await assert.rejects(phone.compose(session,randomUUID(),'Stale version',attachments,[reference]))
  for (let i=0;i<60;i++){
    const turns = await phone.call('history',{session})
    if (turns.length === 1 && turns[0].state === 'completed') break
    await delay(45)
  }
  const [turn,...rest] = await phone.call('history',{session})
  assert.deepEqual(rest,[])
  assert.equal(turn.state,'completed')
  assert.match(turn.output,/Write tests first\./)
  assert.match(turn.output,/before/)
  assert.equal((await phone.call('attachment',{session,task,index:0})).sha256,file.sha256)
  const removed = await phone.memory(session,'remove',{scope:next.scope,previous:{id:next.id,revision:next.revision}})
  const recovered = await phone.memory(session,'undo',{scope:next.scope,previous:{id:removed.id,revision:removed.revision}})
  assert.equal(recovered.text,next.text)
  assert.equal((await phone.workspace(session,'find',{path:'.',query:'before'})).items.some(hit=>hit.path.endsWith('note.txt')),true)
  const gate = await phone.workspace(session,'write',{path:'note.txt',expected:'before',content:'after'})
  const pending = await phone.call('approvals',{session})
  assert.equal(pending[0].id,gate.id)
  assert.equal(await readFile(cwd+'/note.txt','utf8'),'before')
  await phone.call('decide',{id:gate.id,allow:true})
  for (let i=0;i<50 && await readFile(cwd+'/note.txt','utf8')!=='after';i++) await delay(30)
  assert.equal(await readFile(cwd+'/note.txt','utf8'),'after')
  assert.match(await phone.workspace(session,'git_status'),/note.txt/)
  const change = await phone.gitChange(session,'stage','note.txt')
  assert.equal(change.state,'pending')
  await phone.call('decide',{id:change.id,allow:true})
  for(let i=0;i<40;++i){
    if((await phone.workspace(session,'git_diff',{staged:true})).includes('+after')) break
    await delay(40)
  }
  assert.match(await phone.workspace(session,'git_diff',{staged:true}),/\+after/)
  const id = await phone.workspace(session,'open_terminal',{rows:24,cols:80})
  assert.ok((await phone.workspace(session,'terminals')).includes(id))
  await phone.workspace(session,'input',{id,data:"printf 'hello%s\\n' world\r"})
  let after=0, output=''
  for(let i=0; i<25 && !output.includes('helloworld');i++) {
    for (const event of await phone.call('events',{session,after,wait_ms:250})) {
      after=event.seq
      if(event.kind==='TerminalOutput') output+=Buffer.from(JSON.parse(event.text).base64,'base64').toString()
    }
  }
  assert.match(output,/helloworld/)
  const snapshot = await phone.workspace(session,'terminal_screen',{id})
  assert.match(snapshot.lines.join('\n'),/helloworld/)
  assert.ok(snapshot.after > status.cursor)
  await phone.workspace(session,'resize',{id,rows:18,cols:40})
  const screen = await phone.workspace(session,'terminal_screen',{id})
  assert.deepEqual([screen.rows,screen.cols],[18,40])
  await phone.workspace(session,'close_terminal',{id})
  await phone.call('pin',{session,pinned:true})
  const stats = await phone.call('create',{title:'统计会话',agent:'structured'})
  await phone.call('submit',{session:stats.id,id:randomUUID(),prompt:'first'})
  const flow = await phone.operation('workflow','save',{workflow:{id:randomUUID(),name:'清单',
    nodes:[{key:'scope',step:{type:'question',question:'确认范围'}}]}})
  const run = await phone.operation('workflow','start',{session,id:flow.id,request_id:randomUUID(),input:''})
  for(let i=0;i<80;i++){
    if ((await phone.call('board'))[0].question_run === run.id && (await phone.report(7,'')).rows.length) break
    await delay(60)
  }
  const [first] = await phone.call('board')
  assert.equal(first.session.id,session)
  assert.ok(first.pinned)
  assert.equal(first.questions,1)
  assert.equal(first.question_run,run.id)
  const question=(await phone.call('inbox')).find(notice=>notice.kind==='WorkflowQuestion')
  assert.equal(question.reference,run.id)
  assert.equal(question.seen,false)
  assert.equal(question.waiting,true)
  assert.equal(noticeWaiting(question),true)
  assert.equal(noticeCategory(question),'待办')
  await phone.call('set_notice',{seq:question.seq,seen:true})
  assert.equal((await phone.call('inbox')).find(n=>n.seq===question.seq).seen,true)
  assert.equal((await host.call('inbox')).find(n=>n.seq===question.seq).seen,false)
  const detail=await phone.operation('workflow','inspect',{run:question.reference})
  assert.equal(detail.run.question,'确认范围')
  await assert.rejects(phone.operation('workflow','answer',{run:run.id,node:'stale',text:'bad'}))
  await phone.operation('workflow','answer',{run:run.id,node:detail.run.node,text:'worktree'})
  assert.equal((await phone.operation('workflow','inspect',{run:run.id})).run.output,'worktree')
  assert.equal((await phone.call('inbox')).find(n=>n.seq===question.seq).waiting,false)
  assert.equal(noticeWaiting({...question,waiting:false}),false)
  assert.equal(noticeCategory({...question,waiting:false}),'其他')
  const legacyQuestion = {...question}
  delete legacyQuestion.waiting
  assert.equal(noticeWaiting(legacyQuestion),true)
  assert.equal(noticeCategory(legacyQuestion),'待办')
  assert.equal(noticeWaiting({seq:1,session:'s',title:'',kind:'PermissionRequested',seen:false,created:0}),true)
  assert.equal(noticeCategory({seq:2,session:'s',title:'',kind:'TaskFailed',seen:false,created:0}),'异常')
  const doc = await host.operation('artifact','save',{session,title:'设计',format:'text',expected:0,content:'initial'})
  const referenceID=doc.artifact.id
  await phone.operation('artifact','comment',{id:referenceID,version:1,anchor:'A',body:'check'})
  const comment=(await phone.call('inbox')).find(n=>n.kind==='ArtifactCommented')
  assert.equal(comment.waiting,false)
  assert.equal(noticeWaiting(comment),false)
  assert.equal(noticeCategory(comment),'其他')
  await host.operation('artifact','save',{session,id:referenceID,title:'设计',format:'text',expected:1,content:'replacement'})
  assert.equal(comment.version,1)
  const old=await phone.revision(comment.reference,comment.version)
  assert.equal(old.content,'initial')
  assert.equal((await phone.revision(referenceID,0)).content,'replacement')
  await phone.operation('artifact','resolve',{comment:old.comments[0].id,resolved:true})
  assert.equal((await phone.revision(referenceID,1)).comments[0].resolved,true)
  const report=await phone.report(7,stats.id)
  assert.equal(report.timeline.length,7)
  assert.deepEqual(report.rows.map(row=>[row.provider,row.input,row.cached,row.output,row.cost_usd]),[['fixture',7,2,1,0.01]])
  assert.equal(report.timeline.reduce((n,d)=>n+d.turns,0),1)
  assert.deepEqual((await phone.report(0,'')).rows,report.rows)
  assert.deepEqual(sumUsage(report.rows),{input:7,output:1,cached:2,turns:1,cost_usd:0.01})
  assert.equal(sumUsage([]).cost_usd,null)
  assert.equal(sumUsage([{...report.rows[0],cost_usd:0}]).cost_usd,0)
  assert.equal(sumUsage([...report.rows,{...report.rows[0],cost_usd:null}]).cost_usd,null)
  assert.deepEqual((await phone.report(7,session)).rows,[])
  await assert.rejects(phone.report(367,stats.id))
  const contact = await phone.call('create',{title:'补充验收',agent:'steering'})
  const history = () => phone.call('history',{session:contact.id})
  const submitted = await phone.call('submit',{id:randomUUID(),session:contact.id,prompt:'one'})
  for(let n=0;n<80 && !(await history())[0].steerable;n++) await delay(40)
  assert.equal((await history())[0].steerable,true)
  const request = [contact.id, submitted.id, randomUUID(), '本轮也检查测试覆盖']
  await host.call('device_role',{id:key.id,role:'viewer'})
  await assert.rejects(phone.steer(...request),/403/)
  await host.call('device_role',{id:key.id,role:'maintainer'})
  await phone.steer(...request)
  for(let n=0;n<80 && (await history())[0].state!=='completed';n++) await delay(40)
  await phone.steer(...request)
  const turns = await history()
  assert.equal(turns.length,1)
  assert.equal(turns[0].state,'completed')
  assert.equal(turns[0].output,'ready+accepted')
  assert.deepEqual(turns[0].steering,[{id:request[2],text:request[3],state:'injected'}])
  {
    const writer = await phone.call('create',{title:'表单集成',agent:'writer'})
    const formHistory = () => phone.call('history',{session:writer.id})
    const turn = await phone.call('submit',{id:randomUUID(),session:writer.id,prompt:'typed'})
    for(let n=0;n<80 && !pendingQuestion(await formHistory(),writer.id);n++) await delay(40)
    const target = pendingQuestion(await formHistory(),writer.id)
    assert.equal(target.task,turn.id)
    assert.equal(target.item.agent,'writer')
    const fields = target.item.form.fields
    const replies = initialReplies(target.item)
    const index = key=>fields.findIndex(v=>v.key===key)
    const choose = (key,value)=>{
      const i=index(key)
      replies[i]=toggleChoice(fields[i],replies[i],value)
    }
    const replace = (key,value)=>{replies[index(key)].selection=[value]}
    assert.equal(repliesValid(target.item,replies),false)
    assert.deepEqual(replies[index('merge')].selection,['false'])
    await assert.rejects(phone.answerQuestion(target,'accept',replies))
    choose('scope','both')
    choose('tags','X')
    choose('tags','Y')
    choose('tags','Z')
    replace('scale','-0.25')
    replace('quantity','7')
    replace('title','transient-user-input')
    assert.equal(repliesValid(target.item,replies),false)
    choose('tags','X')
    assert.equal(repliesValid(target.item,replies),true)
    await host.call('device_role',{id:key.id,role:'viewer'})
    assert.equal(pendingQuestion(await formHistory(),writer.id),undefined)
    await assert.rejects(phone.answerQuestion(target,'accept',replies),/403/)
    await host.call('device_role',{id:key.id,role:'maintainer'})
    await phone.answerQuestion(target,'accept',replies)
    await assert.rejects(phone.answerQuestion(target,'decline',[]),/400/)
    for(let n=0;n<80 && (await formHistory())[0].state!=='completed';n++) await delay(40)
    assert.equal(pendingQuestion(await formHistory(),writer.id),undefined)
    assert.equal((await formHistory())[0].output,'answer verified')
    console.log('PASS: pending agent questions, field types, multi-select, cross-role projection and single reply')
  }
  {
    const writer = await phone.call('create',{title:'计划联调',agent:'writer'})
    const work = () => phone.call('history',{session:writer.id})
    await phone.call('submit',{id:randomUUID(),session:writer.id,prompt:'progress'})
    for(let n=0;n<80 && !pendingQuestion(await work(),writer.id);n++) await delay(40)
    const rows=await work()
    const {progress}=rows[0]
    assert.equal(turnState(rows[0]),'question')
    assert.equal(progressSummary(progress),'计划  1 / 4    ·    工具  3')
    assert.deepEqual(progressFocus(progress),{text:'确认本次改动范围',state:'running'})
    assert.deepEqual(progress.tools.map(t=>toolLabel(t.kind)),['搜索','读取文件','执行命令'])
    assert(!JSON.stringify(progress).includes('internal-marker'))
    const q=pendingQuestion(rows,writer.id)
    const replies=initialReplies(q.item)
    const i=q.item.form.fields.findIndex(f=>f.key==='scope')
    replies[i]=toggleChoice(q.item.form.fields[i],replies[i],'both')
    await phone.answerQuestion(q,'accept',replies)
    for(let n=0;n<80 && (await work())[0].state!=='completed';n++) await delay(40)
    const [finished]=await work()
    assert.equal(turnState(finished),'completed')
    assert.equal(progressSummary(finished.progress),'计划  4 / 4    ·    工具  3')
    assert.equal(progressFocus(finished.progress),undefined)
    assert(finished.progress.tools.every(t=>t.state==='completed'))
    console.log('PASS: ArkTS task summary, focused step, tool projection and final update')
  }
  await host.call('pair_revoke',{id:key.id})
  await assert.rejects(phone.call('status'),/401/)
  console.log('PASS: Harmony wire contract, pairing, project access overrides, agent controls, roles, board, memory versions, attachments, approval, Git, PTY screen, pins, workflow answers, waiting notices, artifact revisions, usage, mid-turn delivery + retry, revocation')
} finally {
  if (server.exitCode===null && server.signalCode===null) {
    const stopped=once(server,'exit')
    server.kill()
    await stopped
  }
  await rm(cwd,{recursive:true,force:true})
}
