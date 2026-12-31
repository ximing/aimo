import { callbackPrefix } from '../core/LoginAttempt'
import { AbilityConstant, Configuration, errorManager, UIAbility, Want } from '@kit.AbilityKit'
import { display, KeyboardAvoidMode, window } from '@kit.ArkUI'
import { watchHealth, unwatchHealth } from '../core/Health'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { initAccount } from '../account/Preferences'
import { paintChrome, resourceColor } from '../design/Chrome'
import { notificationIsReview, notificationMemoId, unwatchPushToken, watchPushToken } from '../account/Push'
import { discardImports, receiveShare } from '../incoming/Inbox'
import { Crease } from '../core/Layout'
import { api } from '../core/Api'
import { audioPlayer } from '../core/AudioPlayer'

export default class EntryAbility extends UIAbility {
  private main?: window.Window
  private readonly onRejection: errorManager.GlobalObserver = (_reason: errorManager.GlobalError): void => {
    // Exceptions may include note data, file names or request URLs.
    hilog.error(0x0000, 'Aimo', 'Unhandled promise rejection')
  }

  private navigate(want: Want): void {
    if (want.uri?.startsWith(callbackPrefix)) {
      AppStorage.setOrCreate('oidc.return', want.uri)
      return
    }
    if (want.action === 'ohos.want.action.sendData') {
      receiveShare(want, this.context.cacheDir).catch(() => {})
      return
    }
    const target = want.parameters?.['aimoTarget']
    const id = notificationMemoId(want)
    if (id || notificationIsReview(want)) AppStorage.setOrCreate('openFromPush', id || '@review')
    else if (target === 'home' || target === 'compose' || target === 'insights') {
      AppStorage.setOrCreate('openFromPush', '@' + target)
    }
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      errorManager.on('globalUnhandledRejectionDetected', this.onRejection)
    } catch (_) {}
    watchHealth()
    initAccount(this.context)
    watchPushToken(this)
    this.navigate(want)
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.navigate(want)
  }

  private measure = (): void => {
    const folds: Crease[] = []
    try {
      const win = this.main
      if (win && display.isFoldable() && display.getFoldStatus() !== display.FoldStatus.FOLD_STATUS_FOLDED) {
        const bounds = win.getWindowProperties().windowRect
        const region = display.getCurrentFoldCreaseRegion()
        const context = win.getUIContext()
        for (const crease of region.creaseRects) {
          folds.push(new Crease(context.px2vp(crease.left - bounds.left), context.px2vp(crease.top - bounds.top),
            context.px2vp(crease.width), context.px2vp(crease.height)))
        }
      }
    } catch (_) {
      // No hinge metadata on this display. The root still observes the app's actual available area.
    }
    AppStorage.setOrCreate('folds', folds)
  }

  onConfigurationUpdate(_config: Configuration): void {
    this.applyChrome()
  }

  private canvasColors(): string[] | undefined {
    try {
      const manager = this.context.resourceManager
      return [resourceColor(manager.getColorByNameSync('paper')), resourceColor(manager.getColorByNameSync('ink'))]
    } catch (_) {
      return undefined
    }
  }

  private applyChrome(): void {
    const win = this.main
    if (!win) return
    const colors = AppStorage.get<boolean>('chrome.viewer') === true
      ? ['#FF0A0D0E', '#FFF2F4F5']
      : this.canvasColors()
    if (!colors) return
    paintChrome(win, colors[0], colors[1])
  }

  onWindowStageCreate(stage: window.WindowStage): void {
    try {
      this.main = stage.getMainWindowSync()
      this.main.setWindowLayoutFullScreen(false).catch(() => {})
      this.applyChrome()
    } catch (_) {}
    stage.loadContent('pages/Index', (error) => {
      const win = this.main
      if (error.code || !win) return
      this.applyChrome()
      win.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE_WITH_CARET)
      this.measure()
      try {
        if (display.isFoldable()) {
          win.on('windowRectChange', this.measure)
          display.on('foldStatusChange', this.measure)
          display.on('foldDisplayModeChange', this.measure)
        }
      } catch (_) {}
    })
  }

  onForeground(): void {
    AppStorage.setOrCreate('appInBackground', false)
    AppStorage.setOrCreate('workspaceActive', Date.now())
  }

  onBackground(): void {
    AppStorage.setOrCreate('appInBackground', true)
    AppStorage.setOrCreate('appBackground', Date.now())
    audioPlayer.pause()
  }

  onWindowStageDestroy(): void {
    try {
      if (display.isFoldable()) {
        this.main?.off('windowRectChange', this.measure)
        display.off('foldStatusChange', this.measure)
        display.off('foldDisplayModeChange', this.measure)
      }
    } catch (_) {}
    this.main = undefined
  }

  onDestroy(): void {
    unwatchHealth()
    try {
      errorManager.off('globalUnhandledRejectionDetected', this.onRejection)
    } catch (_) {}
    audioPlayer.release()
    api.closeSession()
    discardImports()
    unwatchPushToken()
  }
}
