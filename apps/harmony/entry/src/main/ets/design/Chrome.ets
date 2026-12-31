import { window } from '@kit.ArkUI'

// Resource colors may arrive without an alpha byte. System bars treat that as fully transparent.
export function resourceColor(value: number): string {
  let argb = value >>> 0
  if ((argb >>> 24) === 0) {
    argb = (argb | 0xff000000) >>> 0
  }
  return '#' + argb.toString(16).padStart(8, '0')
}

// The platform default is #66000000, which reads darker than the page behind it.
export function paintChrome(win: window.Window, background: string, content: string): void {
  try {
    win.setWindowBackgroundColor(background)
  } catch (_) {}
  win.setWindowSystemBarProperties({
    statusBarColor: background,
    navigationBarColor: background,
    statusBarContentColor: content,
    navigationBarContentColor: content
  }).catch(() => {})
}
