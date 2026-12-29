// Exercise the same seed used in the signed bundle without touching the local profile.
import { strict as assert } from 'node:assert'
import { execFileSync } from 'node:child_process'
import { createRequire } from 'node:module'
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { dirname, join } from 'node:path'

const source = join(homedir(), '.dsh/profiles')
const yaml = createRequire(join(source, 'acp/package.json'))('js-yaml')
const home = mkdtempSync(join(tmpdir(), 'meridian-profile-'))
const profiles = join(home, '.dsh/profiles')
const profile = join(profiles, 'meridian')
const patch = join(profile, 'cordis.patch.yml')
const work = join(home, 'AGI/meridian-agent')
const instructions = join(work, 'AGENTS.md')
const projects = join(work, 'memory/projects.md')
const skills = join(work, 'skills')
const templates = join(dirname(process.argv[2]), 'workspace')
const read = file => readFileSync(file, 'utf8')
const setup = () => execFileSync(process.execPath, [process.argv[2], home], { stdio: 'inherit' })

function checkWorkspace(config) {
  const loader = config.find(row => row.id === 'skill-filesystem').config
  assert.deepEqual(loader.customSkillDirs, [skills])
  assert.equal(loader.includeDefaultRoots, false)
  assert.equal(read(instructions), read(join(templates, 'AGENTS.md')))
  for (const tool of ['meridian_work_list', 'meridian_work_inspect', 'meridian_digest']) {
    assert.ok(read(instructions).includes(tool))
  }
  assert.deepEqual(readdirSync(skills).sort(), ['codex-cooperation', 'local-development'])
  for (const name of readdirSync(skills)) {
    assert.equal(read(join(skills, name, 'SKILL.md')), read(join(templates, 'skills', name, 'SKILL.md')))
  }
}

function checkUpgrade() {
  const old = '按问题选择工具。工单先列清单再按 ID 查，复盘先读全量目录，逐项证实关键进展，单任务简报先取时间线。后台任务一定用相应的 commit 工具提交，检查工具结果后再回复。不要用普通文本代替写回。'
  writeFileSync(instructions, '# Meridian 工作约定\n' + old + '\n保留我的发布约定。')
  writeFileSync(projects, read(projects) + '\n自己的项目与入口。')
  const retired = ['lane-review', 'timeline-brief', 'work-digest']
  for (const name of [...retired, 'my-skill']) {
    mkdirSync(join(skills, name))
    writeFileSync(join(skills, name, 'SKILL.md'), name + ' 的自定义内容')
  }
  for (const name of ['digests', 'lanes']) {
    mkdirSync(join(work, 'memory', name))
    writeFileSync(join(work, 'memory', name, 'history.md'), '已有记录')
  }
  setup()
  const upgraded = read(instructions)
  assert.ok(upgraded.includes('meridian_work_inspect') && !upgraded.includes('commit 工具'))
  assert.ok(upgraded.endsWith('保留我的发布约定。'))
  setup()
  assert.equal(read(instructions), upgraded)
  assert.ok(read(projects).endsWith('自己的项目与入口。'))
  assert.deepEqual(readdirSync(skills).sort(), ['codex-cooperation', 'local-development', 'my-skill'])
  assert.equal(read(join(skills, 'my-skill/SKILL.md')), 'my-skill 的自定义内容')
  const archives = readdirSync(work).filter(name => name.startsWith('retired-skills-v7-'))
  assert.equal(archives.length, 1)
  for (const name of retired) {
    assert.equal(read(join(work, archives[0], name, 'SKILL.md')), name + ' 的自定义内容')
  }
  for (const name of ['digests', 'lanes']) {
    assert.equal(read(join(work, 'memory', name, 'history.md')), '已有记录')
  }
}

try {
  mkdirSync(profiles, { recursive: true })
  for (const name of ['acp', 'node_modules']) symlinkSync(join(source, name), join(profiles, name))
  setup()
  const initial = read(patch)
  setup()
  assert.equal(read(patch), initial)
  const config = yaml.load(initial)
  checkWorkspace(config)
  const provider = config.find(row => row.id === 'llm-pi-ai').config.providers['kimi-coding']
  const first = provider.models[0]
  assert.equal(first.id, 'k3.2-flash')
  assert.equal(first.contextWindow, 1048576)
  assert.equal(first.maxTokens, 131072)
  assert.equal(first.compat.forceAdaptiveThinking, true)
  assert.deepEqual(Object.keys(first.reasoningEfforts), ['low', 'high', 'max'])
  assert.equal(provider.api, 'anthropic-messages')
  assert.equal(provider.baseURL, 'https://api.kimi.com/coding')
  assert.equal(provider.apiKeyEnv, 'KIMI_API_KEY')
  const route = config.find(row => row.id === 'acp').config
  assert.deepEqual(route, { provider: 'kimi-coding', model: 'k3.2-flash' })
  assert.equal(config.find(row => row.id === 'fluent-output').disabled, true)
  route.model = 'k3'
  delete route.provider
  first.maxTokens = 10000
  delete first.contextWindow
  delete provider.apiKeyEnv
  provider.models = [first]
  writeFileSync(patch, yaml.dump(config))
  writeFileSync(instructions, '自定义说明')
  rmSync(projects)
  setup()
  const fixed = yaml.load(read(patch))
  assert.equal(fixed.find(row => row.id === 'acp').config.model, 'k3')
  assert.equal(fixed.find(row => row.id === 'acp').config.provider, 'kimi-coding')
  const restored = fixed.find(row => row.id === 'llm-pi-ai').config.providers['kimi-coding']
  assert.equal(restored.models.length, 3)
  assert.equal(restored.apiKeyEnv, 'KIMI_API_KEY')
  assert.equal(restored.models[0].maxTokens, 10000)
  assert.equal(restored.models[0].contextWindow, 1048576)
  assert.equal(read(instructions), '自定义说明')
  assert.equal(read(projects), read(join(templates, 'memory/projects.md')))
  checkUpgrade()
  console.log('PASS Profile · V8 instructions and skills, upgrade twice, retired skills archived, history and user edits preserved, model settings restored')
} finally {
  rmSync(home, { recursive: true, force: true })
}
