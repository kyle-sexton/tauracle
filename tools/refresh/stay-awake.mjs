import { spawn } from 'node:child_process';

// Two minutes after a task woke it, Windows sleeps again: https://learn.microsoft.com/windows/win32/power/system-wake-up-events
export function stayAwake() {
  if (process.platform !== 'win32') return () => {};
  const script = `$power = Add-Type -PassThru -Name Power -Namespace Tauracle -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);'; [void]$power::SetThreadExecutionState([uint32]'0x80000001'); Wait-Process -Id ${process.pid}`;
  const child = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script], {
    stdio: 'ignore',
    windowsHide: true,
  });
  child.on('error', () => {});
  child.unref();
  return () => child.kill();
}
