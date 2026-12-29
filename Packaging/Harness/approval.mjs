// DSH only requests permission when a pre-execution policy returns ask.
// Route every invocation (including MCP and shell) through the owning ACP session.
export const name = 'meridian-approval'
export const inject = ['tools', 'approval']
export function apply(ctx) {
  ctx.on('tools/pre-execute', async (exec, next) => {
    const result = await next()
    if (result.kind !== 'allow') return result
    return { kind: 'ask', reason: exec.name }
  }, { prepend: true })
  process.stderr.write('Meridian approval ready\n')
}
