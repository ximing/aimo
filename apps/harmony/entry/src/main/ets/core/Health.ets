import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit'

// Never print event payloads. They may contain stacks, file paths and page arguments.
interface Timing {
  animation_finish_time?: number
  duration?: number
  max_app_frametime?: number
}

function metric(value?: number): number {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? Math.round(value) : -1
}

const monitored: string[] = [
  hiAppEvent.event.APP_CRASH, hiAppEvent.event.APP_FREEZE, hiAppEvent.event.MAIN_THREAD_JANK,
  hiAppEvent.event.SCROLL_JANK, hiAppEvent.event.APP_LAUNCH
]

const watcher: hiAppEvent.Watcher = {
  name: 'AimoHealth',
  appEventFilters: [{ domain: hiAppEvent.domain.OS, names: monitored }],
  onReceive: (domain: string, groups: hiAppEvent.AppEventGroup[]) => {
    if (domain !== hiAppEvent.domain.OS) return
    for (const group of groups) {
      if (!monitored.includes(group.name) || !group.appEventInfos.length) continue
      hilog.info(0, 'AimoHealth', '%{public}s count=%{public}d', group.name, group.appEventInfos.length)
      for (const event of group.appEventInfos) {
        const timing = event.params as Timing
        if (group.name === hiAppEvent.event.APP_LAUNCH) {
          hilog.info(0, 'AimoHealth', 'launch_ms=%{public}d', metric(timing?.animation_finish_time))
        } else if (group.name === hiAppEvent.event.SCROLL_JANK) {
          hilog.info(0, 'AimoHealth', 'scroll_ms=%{public}d max_app_frame_ms=%{public}d',
            metric(timing?.duration), metric(timing?.max_app_frametime))
        }
      }
    }
  }
}

let watching: boolean = false

export function watchHealth(): void {
  if (watching) return
  try {
    hiAppEvent.addWatcher(watcher)
    watching = true
  } catch (_) {
    hilog.warn(0, 'AimoHealth', 'System events unavailable')
  }
}

export function unwatchHealth(): void {
  if (!watching) return
  try { hiAppEvent.removeWatcher(watcher) } catch (_) {}
  watching = false
}
