// Use the YAML implementation shipped with the local DSH installation.
import { createRequire } from 'node:module'
import { dirname, join } from 'node:path'
import { existsSync, mkdirSync, readFileSync, writeFileSync, renameSync } from 'node:fs'
import { installWorkspace } from './workspace.mjs'

const home = process.argv[2]
const profiles = join(home, '.dsh/profiles')
const profile = join(profiles, 'meridian')
const workspace = join(home, 'AGI/meridian-agent')
const source = join(profiles, 'acp')
const yaml = createRequire(join(source, 'package.json'))('js-yaml')
const read = file => readFileSync(file, 'utf8')
const mkdir = dir => mkdirSync(dir, { recursive: true, mode: 0o700 })

function seed(file, content) {
  if (existsSync(file)) return
  mkdir(dirname(file))
  writeFileSync(file, content, { mode: 0o600, flag: 'wx' })
}

function patch() {
  const acp = yaml.load(read(join(source, 'cordis.patch.yml')))
  const defaults = acp.find(row => row.id === 'llm-pi-ai').config.providers
  const acpKimiModels = defaults['kimi-coding']?.models ?? []
  const kimi = defaults['kimi-coding'] = {
    displayName: 'Kimi', api: 'anthropic-messages', baseURL: 'https://api.kimi.com/coding',
    apiKeyEnv: 'KIMI_API_KEY', reasoning: 'high',
    models: ['k3.2-flash', 'k3.1-pro', 'k3'].map(id => ({
      id, name: 'Kimi ' + id, contextWindow: 1048576, maxTokens: 131072,
      compat: { allowEmptySignature: true, forceAdaptiveThinking: true },
      input: ['text', 'image'], reasoningEfforts: { low: 'low', high: 'high', max: 'max' }
    }))
  }
  // Keep future ACP catalog additions, without copying a login or changing a user's overrides.
  for (const model of acpKimiModels) {
    if (!kimi.models.some(entry => entry.id === model.id)) kimi.models.push(model)
  }
  for (const id of ['glm-5.4', 'gpt-6.3-astra']) {
    const route = defaults.xai
    if (route && new URL(route.baseURL).hostname === 'code.limixai.com' && !route.models.some(m => m.id === id)) {
      route.models.push({ ...route.models[0], id, name: id, input: ['text', 'image'] })
    }
  }
  const file = join(profile, 'cordis.patch.yml')
  const current = existsSync(file) ? yaml.load(read(file)) ?? [] : []
  let changed = false
  function fill(target, values) {
    for (const [key, value] of Object.entries(values)) {
      if (target[key] !== undefined) continue
      target[key] = value
      changed = true
    }
  }
  function add(row) {
    const hit = current.find(entry => row.id ? entry.id === row.id :
      entry.insert?.some(item => item.id === 'meridian-approval'))
    if (hit) {
      if (row.config) {
        fill(hit, { config: {} })
        fill(hit.config, row.config)
      }
      return hit
    }
    changed = true
    current.push(row)
    return row
  }
  for (const id of ['fluent-output', 'ui-multi-window', 'ui-adaptive-update', 'ui-provider-quota',
    'ui-selection-actions', 'ui-product-companion', 'ui-plain-chat', 'ui-skill-manager', 'better-sidebar',
    'conversation-import', 'token-overview', 'session-modes', 'memory-board', 'memory-system', 'runtime-pulse',
    'team-work', 'parallel-development', 'delivery-pipeline', 'tool-result-pruner', 'spill-policy']) {
    add({ id, disabled: true })
  }
  add({ id: 'plugin-package-inventory-deepseek', config: { enabled: false } })
  add({ id: 'approval', config: { policy: 'ask' } })
  add({ id: 'permission', config: { presets: { meridian: { sandbox: 'danger-full-access', approval: 'ask' } }, defaultPreset: 'meridian' } })
  add({ insert: [{ id: 'meridian-approval', name: join(profile, 'approval.mjs') }] })
  add({ id: 'agent-instructions', config: { dshHome: profile, maxBytes: 65536 } })
  add({ id: 'skill-filesystem', config: {
    includeDefaultRoots: false, customSkillDirs: [join(workspace, 'skills')], watch: false
  } })
  add({ id: 'session-persistence-jsonl', config: { root: join(profile, 'sessions') } })
  add(acp.find(entry => entry.id === 'llm-deepseek'))
  const providers = add({ id: 'llm-pi-ai', config: { providers: {} } }).config.providers
  for (const [id, config] of Object.entries(defaults)) {
    if (!providers[id]) {
      providers[id] = config
      changed = true
    } else {
      const provider = providers[id]
      fill(provider, config)
      for (const model of config.models ?? []) {
        const previous = provider.models.find(entry => entry.id === model.id)
        if (previous) fill(previous, model)
        else {
          provider.models.push(model)
          changed = true
        }
      }
    }
  }
  add({ id: 'acp', config: { provider: 'kimi-coding', model: 'k3.2-flash' } })
  if (changed) {
    const temp = file + '.' + process.pid
    writeFileSync(temp, yaml.dump(current, { noRefs: true, lineWidth: -1 }), { mode: 0o600 })
    renameSync(temp, file)
  }
}

const resources = import.meta.dirname
installWorkspace(workspace)
for (const file of ['cordis.yml', 'pnpm-workspace.yaml']) seed(join(profile, file), read(join(source, file)))
const manifest = JSON.parse(read(join(source, 'package.json')))
manifest.name = 'dsh-profile-meridian'
seed(join(profile, 'package.json'), JSON.stringify(manifest, null, 2) + '\n')
seed(join(profile, 'approval.mjs'), read(join(resources, 'approval.mjs')))
patch()
