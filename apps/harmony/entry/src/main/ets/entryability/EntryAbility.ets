import { callbackPrefix } from '../core/LoginAttempt'
import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit'
import { display, KeyboardAvoidMode, window } from '@kit.ArkUI'
import { initAccount } from '../account/Preferences'
import { notificationIsReview, notificationMemoId, unwatchPushToken, watchPushToken } from '../account/Push'
import { discardImports, receiveShare } from '../incoming/Inbox'
import { Crease } from '../core/Layout'

export default class EntryAbility extends UIAbility {
  private main?: window.Window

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

  onWindowStageCreate(stage: window.WindowStage): void {
    try {
      this.main = stage.getMainWindowSync()
      this.main.setWindowLayoutFullScreen(false).catch(() => {})
    } catch (_) {}
    stage.loadContent('pages/Index', (error) => {
      const win = this.main
      if (error.code || !win) return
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
    AppStorage.setOrCreate('workspaceActive', Date.now())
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
    discardImports()
    unwatchPushToken()
  }
}
