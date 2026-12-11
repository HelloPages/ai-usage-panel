import {spawn, execFile} from 'node:child_process';
import {existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import path from 'node:path';
import readline from 'node:readline';
import {promisify} from 'node:util';
import {fileURLToPath} from 'node:url';

const execFileAsync = promisify(execFile);
const local = process.env.LOCALAPPDATA;
const dataRoot = path.join(local, 'AIUsagePanel');
const statePath = path.join(dataRoot, 'usage.json');
const userPools = ['codex', 'claude', 'antigravity'];
const minute = 60000;
const cliReaders = {codex: readCodex, claude: readClaude, antigravity: readAntigravity};
const cliEnvironment = {...process.env};
for (const key of Object.keys(cliEnvironment)) {
  if (/^(ANTHROPIC_|CLAUDE_CODE_USE_|CLAUDE_CODE_OAUTH_TOKEN$)/.test(key)) delete cliEnvironment[key];
}
const now = () => new Date().toISOString();
const shortTime = value => new Intl.DateTimeFormat('zh-TW', {
  timeZone:'Asia/Taipei', month:'numeric', day:'numeric', hour:'2-digit', minute:'2-digit', hourCycle:'h23'
}).format(new Date(value));
function formatClaudeReset(text) {
  const clean = text.replace(/\s*\(Asia\/Taipei\)\s*$/,'');
  const match = clean.match(/^([A-Za-z]{3}) (\d{1,2}), (\d{1,2})(?::(\d{2}))?\s*(am|pm)$/i);
  if (!match) return clean;
  const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
  const month = months.findIndex(name=>name.toLowerCase()===match[1].toLowerCase())+1;
  if (!month) return clean;
  const hour = Number(match[3]) % 12 + (match[5].toLowerCase()==='pm' ? 12 : 0);
  return month+'/'+match[2]+' '+String(hour).padStart(2,'0')+':'+(match[4]??'00');
}

const quota = used => Math.max(0, Math.min(100, 100 - used));
const percent = value => String(Number(value.toFixed(1))) + '%';

function readState() {
  try { return JSON.parse(readFileSync(statePath,'utf8').replace(/^\uFEFF/, '')); }
  catch (error) { if (error.code === 'ENOENT') return {}; throw error; }
}

function writeState(state) {
  mkdirSync(dataRoot,{recursive:true});
  const draft = statePath + '.' + process.pid + '.tmp';
  writeFileSync(draft,JSON.stringify(state,null,2),'utf8');
  try { renameSync(draft,statePath); }
  finally { rmSync(draft,{force:true}); }
}

function status(text) {
  return {value:'待連線', detail:text};
}

function numberOrNull(value) {
  return typeof value === 'number' && Number.isFinite(value) ? value : null;
}

async function findPackagedCodex() {
  const powershell = path.join(process.env.SystemRoot ?? 'C:\\Windows',
    'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
  const lookup = [
    '$package = Get-AppxPackage -Name OpenAI.Codex | Sort-Object Version -Descending | Select-Object -First 1;',
    'if ($package) { [Console]::WriteLine((Join-Path $package.InstallLocation "app/resources/codex.exe")) }',
  ].join(' ');
  try {
    const { stdout } = await execFileAsync(powershell,
      ['-NoLogo', '-NoProfile', '-NonInteractive', '-Command', lookup],
      { windowsHide: true, timeout: 12000, maxBuffer: 65536 });
    const executable = stdout.trim();
    return path.isAbsolute(executable) && existsSync(executable) ? executable : null;
  } catch { return null; }
}

function appServerQuota(executable) {
  return new Promise((resolve,reject) => {
    const child = spawn(executable,['app-server','--listen','stdio://'],{
      cwd:dataRoot, windowsHide:true, stdio:['pipe','pipe','ignore']
    });
    let finished = false;
    const timer = setTimeout(()=>finish(new Error('Codex 接線逾時')),18000);
    const lines = readline.createInterface({input:child.stdout});
    function finish(error,value) {
      if (finished) return;
      finished = true;
      clearTimeout(timer);
      lines.close();
      child.stdin.end();
      child.kill();
      if (error) reject(error); else resolve(value);
    }
    function send(message) { child.stdin.write(JSON.stringify({jsonrpc:'2.0', ...message})+'\n'); }
    child.on('error', error => finish(error));
    child.on('exit',()=>finish(new Error('Codex App Server 未回傳用量')));
    child.stdin.on('error',()=>finish(new Error('Codex App Server 未回傳用量')));
    lines.on('line',line=>{
      let reply;
      try { reply = JSON.parse(line); } catch { return; }
      if (reply.id !== 1 && reply.id !== 2) return;
      if (reply.error) {
        finish(new Error('Codex 需要登入／無法讀取用量'));
      } else if (reply.id === 1) {
        send({method:'initialized'});
        send({id:2,method:'account/rateLimits/read'});
      } else {
        finish(null,reply.result);
      }
    });
    send({id:1,method:'initialize',params:{clientInfo:{name:'ai-usage-panel',title:'AI Usage Panel',version:'1.5.1'}}});
  });
}

export async function readCodex() {
  let reply;
  try {
    reply = await appServerQuota('codex.exe');
  } catch (error) {
    if (!['ENOENT', 'EACCES', 'EPERM'].includes(error.code)) throw error;
    const packaged = await findPackagedCodex();
    if (!packaged) throw new Error('本機找不到 Codex CLI');
    reply = await appServerQuota(packaged);
  }
  const limits = reply.rateLimitsByLimitId?.codex ?? reply.rateLimits;
  const windows = [limits?.primary,limits?.secondary].filter(item=>Number.isFinite(item?.usedPercent));
  if (!windows.length) throw new Error('Codex 未回傳可顯示的用量');
  const labels = windows.map(item=>{
    const span = item.windowDurationMins === 10080 ? '每週' :
      item.windowDurationMins === 300 ? '5 小時' : item.windowDurationMins + ' 分鐘';
    return span + '剩 ' + percent(quota(item.usedPercent)) +
      (item.resetsAt ? ' · ' + shortTime(item.resetsAt*1000) + ' 重置' : '');
  });
  const resetCredits = parseResetCredits(reply.rateLimitResetCredits);
  return {value:percent(quota(windows[0].usedPercent)),detail:labels.join('\n'),resetCredits};
}

export function parseResetCredits(credits) {
  const count = numberOrNull(credits?.availableCount);
  if (count === null) return undefined;
  const expirySeconds = (credits.credits ?? [])
    .filter(item=>item.status === 'available' && Number.isSafeInteger(item.expiresAt) && item.expiresAt > 0 && item.expiresAt <= 253402300799)
    .map(item=>item.expiresAt)
    .sort((a,b)=>a-b);
  return {availableCount:Math.max(0,Math.trunc(count)),expirySeconds};
}

function claudeExecutable() {
  const packages = path.join(local,'Microsoft','WinGet','Packages');
  if (existsSync(packages)) {
    const name = readdirSync(packages).find(entry=>entry.startsWith('Anthropic.ClaudeCode_'));
    if (name) return path.join(packages,name,'claude.exe');
  }
  return 'claude.exe';
}

async function readClaude() {
  let response;
  try {
    const output = await execFileAsync(claudeExecutable(),[
      '-p','/usage','--output-format','json','--tools=','--setting-sources','project',
      '--permission-mode','plan','--max-turns','1','--no-session-persistence'
    ],{cwd:dataRoot,env:cliEnvironment,windowsHide:true,timeout:45000,maxBuffer:1_000_000});
    response = JSON.parse(output.stdout);
  } catch { throw new Error('Claude Code 未回傳用量，請核對訂閱登入'); }
  if (response.is_error || response.total_cost_usd !== 0 || response.num_turns !== 0) {
    throw new Error('Claude Code 未傳回唯讀用量');
  }
  const windows = [...String(response.result ?? '').matchAll(
    /^Current (session|week(?: \([^)]+\))?):\s*([\d.]+)% used(?:\s*·\s*resets (.+))?/gmi
  )];
  if (!windows.length) throw new Error('Claude Code 目前未提供用量百分比');
  const name = label => {
    if (label.toLowerCase() === 'session') return '5 小時';
    if (/all models/i.test(label)) return '每週全模型';
    const group = label.match(/\(([^)]+)\)/)?.[1];
    return group ? '每週 ' + group : '每週';
  };
  const detail = windows.map(match=>name(match[1]) + '剩 ' + percent(quota(Number(match[2]))) +
    (match[3] ? ' · ' + formatClaudeReset(match[3]) + ' 重置' : '')
  );
  const primary = windows.find(match=>/all models/i.test(match[1])) ?? windows[0];
  return {value:percent(quota(Number(primary[2]))),detail:detail.join('\n')};
}

async function readAntigravity() {
  const installed = path.join(local,'agy','bin','agy.exe');
  let output;
  try {
    output = await execFileAsync(existsSync(installed) ? installed : 'agy.exe',
      ['-p','/usage','--output-format','json'],{cwd:dataRoot,windowsHide:true,timeout:30000,maxBuffer:1_000_000});
  } catch (error) {
    if (error.code === 'ENOENT') throw new Error('未找到 Antigravity CLI');
    throw new Error('Antigravity CLI 需要登入或用量暫時無法讀取');
  }
  return parseAntigravity(JSON.parse(output.stdout));
}

function parseAntigravity(data) {
  const result = data.result ?? data;
  if (result.status !== 'SUCCESS' || result.num_turns !== 0) {
    throw new Error('Antigravity CLI 尚未登入或用量暫時無法讀取');
  }
  const groups = data.command?.data?.groups ?? result.command?.data?.groups ?? [];
  const lines = [];
  const percentages = [];
  for (const group of groups) {
    const groupName = /claude/i.test(group.name) ? 'Claude 與 GPT' : group.name.replace(/ Models$/i,'');
    const buckets = [];
    const resets = [];
    for (const bucket of group.buckets ?? []) {
      if (!Number.isFinite(bucket.remaining_fraction)) continue;
      if (bucket.remaining_fraction < 0 || bucket.remaining_fraction > 1) continue;
      const remaining = Math.round(bucket.remaining_fraction * 100);
      percentages.push(remaining);
      const label = /week/i.test(bucket.id) ? '每週' : /5h/i.test(bucket.id) ? '5 小時' : bucket.window;
      const reset = new Date(bucket.reset_time);
      buckets.push(label+' '+percent(remaining));
      if (reset.valueOf() > 0) resets.push(label+' '+shortTime(reset));
    }
    if (buckets.length) lines.push(groupName+' · '+buckets.join(' / '));
    if (resets.length) lines.push('重置 '+resets.join(' / '));
  }
  if (!lines.length) throw new Error('Antigravity 未傳回可辨識的模型用量');
  return {value:percent(Math.min(...percentages)),detail:lines.join('\n')};
}

export function mergeCheck(prior, record, startedAt) {
  if (record.error) {
    const failures = Math.min((prior?.failureCount ?? 0) + 1, 6);
    const retry = Math.min(10 * minute * 2 ** failures, 120 * minute);
    const next = {
      ...(prior ?? status('尚無用量')), error:record.error, checkedAt:startedAt, failureCount:failures,
      nextAttemptAt:new Date(Date.parse(startedAt)+retry).toISOString()
    };
    return next;
  }
  const same = prior?.value === record.value && prior?.detail === record.detail && !prior?.snapshot &&
    JSON.stringify(prior?.resetCredits) === JSON.stringify(record.resetCredits);
  const verifiedAt = record.observedAt ?? startedAt;
  return {
    ...record, observedAt: (same && prior.observedAt) || verifiedAt,
    checkedAt:startedAt, lastSuccessAt:verifiedAt
  };
}

function update(key, record, startedAt) {
  const state = readState();
  state[key] = mergeCheck(state[key],record,startedAt);
  writeState(state);
}

async function readCli(key, startedAt) {
  let record;
  try { record = {...await cliReaders[key](), observedAt:now()}; }
  catch (error) { record = {error:error instanceof SyntaxError ? 'CLI 回傳的格式無法辨識' : error.message}; }
  update(key,record,startedAt);
  console.log(key + ' ' + (record.error ?? record.value));
}

async function collect() {
  const state = readState();
  const startedAt = now();
  const manual = process.argv.includes('--force');
  const at = Date.parse(startedAt);
  const due = userPools.filter(key => {
    const next = Date.parse(state[key]?.nextAttemptAt);
    return manual || !Number.isFinite(next) || next <= at + 5000;
  });
  await Promise.all(due.map(key => readCli(key, startedAt)));
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  mkdirSync(dataRoot, {recursive: true});
  await collect();
}
