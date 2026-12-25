import { common, ConfigurationConstant } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'

let settings: preferences.Preferences | undefined
let application: common.ApplicationContext | undefined

// Only presentation preferences and the server registration id belong here.
// API credentials and Push Kit tokens are never written to preferences.
export function initAccount(context: common.UIAbilityContext): void {
  application = context.getApplicationContext()
  try {
    settings = preferences.getPreferencesSync(context, { name: 'aimo_account' })
    applyTheme(readPreference('theme'))
  } catch {
    // A preference failure must not prevent cold start or login.
  }
}

export function readPreference(name: string): string {
  try {
    const value = settings?.getSync(name, '')
    return typeof value === 'string' ? value : ''
  } catch {
    return ''
  }
}

export async function writePreference(name: string, value: string): Promise<void> {
  const store = settings
  if (!store) {
    throw new Error('无法保存本机设置')
  }
  const before = readPreference(name)
  try {
    store.putSync(name, value)
    await store.flush()
  } catch {
    try {
      store.putSync(name, before)
    } catch {
      settings = undefined
    }
    throw new Error('无法保存本机设置')
  }
}

function applyTheme(theme: string): void {
  let mode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET
  if (theme === 'light') {
    mode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
  } else if (theme === 'dark') {
    mode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK
  }
  try {
    application?.setColorMode(mode)
  } catch {
    throw new Error('暂时无法更改外观')
  }
}

export async function changeTheme(theme: string): Promise<void> {
  const previous = readPreference('theme')
  applyTheme(theme)
  try {
    await writePreference('theme', theme)
  } catch {
    applyTheme(previous)
    throw new Error('无法保存本机设置')
  }
}
