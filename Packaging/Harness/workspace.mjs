import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

// Replace only the published V7 passages. Keep additions, project rows and custom instructions in place.
function upgrade(file, text) {
  switch (file) {
    case 'AGENTS.md':
      return text
        .replace('按问题选择工具。工单先列清单再按 ID 查，复盘先读全量目录，逐项证实关键进展，单任务简报先取时间线。后台任务一定用相应的 commit 工具提交，检查工具结果后再回复。不要用普通文本代替写回。',
          '任务进展用 meridian_work_list 和 meridian_work_inspect 查询，周期总结用 meridian_digest。交付事实以 AI 主动打卡为准，缺记录时直接说明，不根据会话、文件和 Git 活动推测进度。')
        .replace('工单用 meridian://pipeline?id=工单ID', '任务用 meridian://pipeline?id=任务ID')
        .replace('先读 memory/projects.md 和相关的 memory/lanes、memory/digests 档案。', '涉及工作区时先读 memory/projects.md。')
        .replace('后台任务通过 Meridian 工具取证，只能直接读取本工作区的 memory 和 skills。记忆由相应的提交工具写入。', '')
    case 'memory/projects.md':
      return text.replace('工单与周期档案分别放在 lanes 和 digests 子目录。', '')
    case 'skills/codex-cooperation/SKILL.md':
      return text.replace('先用 meridian_codex_threads 核实线程、目录、最近一轮和是否仍在运行。', '先用 meridian_codex_threads 核实线程、目录和最近更新时间。')
    default:
      return text
  }
}

export function installWorkspace(root) {
  const templates = join(import.meta.dirname, 'workspace')
  function install(path) {
    mkdirSync(join(root, path), { recursive: true, mode: 0o700 })
    for (const entry of readdirSync(join(templates, path), { withFileTypes: true })) {
      if (entry.name.startsWith('.')) continue
      const file = join(path, entry.name)
      if (entry.isDirectory()) {
        install(file)
        continue
      }
      const target = join(root, file)
      if (!existsSync(target)) {
        writeFileSync(target, readFileSync(join(templates, file)), { mode: 0o600, flag: 'wx' })
        continue
      }
      const current = readFileSync(target, 'utf8')
      const updated = upgrade(file, current)
      if (updated === current) continue
      const temp = target + '.' + process.pid
      writeFileSync(temp, updated, { mode: 0o600, flag: 'wx' })
      renameSync(temp, target)
    }
  }
  install('')

  // An entire retired skill may include local notes and scripts. Move it outside DSH's skill root.
  const skills = join(root, 'skills')
  const retired = ['lane-review', 'timeline-brief', 'work-digest'].filter(name => existsSync(join(skills, name)))
  if (!retired.length) return
  const archive = mkdtempSync(join(root, 'retired-skills-v7-'))
  for (const name of retired) renameSync(join(skills, name), join(archive, name))
}
