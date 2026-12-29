import { Want } from '@kit.AbilityKit'
import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit'
import { isSessionSignedOut, readStoredSessionSync } from '../core/Api'
import { cardData, emptySummary, forgetDimension, readDimension, readSummary, rememberDimension, widgetEpoch } from './WidgetData'
import { syncWidgetFromExtension } from './WidgetSync'

export default class AimoFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const dimParam = want?.parameters?.[formInfo.FormParam.DIMENSION_KEY]
    const idParam = want?.parameters?.[formInfo.FormParam.IDENTITY_KEY]
    const dim = typeof dimParam === 'number' && dimParam >= 2 ? dimParam : 3
    const formId = typeof idParam === 'string' ? idParam : ''
    const epoch = widgetEpoch(this.context)
    const cached = readSummary(this.context)
    let initial = emptySummary()
    if (cached.owner) {
      // A raw token (login in progress), locked Asset Store or another account
      // is never sufficient to show the old preview, even for the first frame.
      const auth = readStoredSessionSync(this.context.filesDir || '')
      if (auth.state === 'authenticated' && auth.session?.uid === cached.owner &&
        epoch === widgetEpoch(this.context) && !isSessionSignedOut(this.context.filesDir)) {
        initial = cached
      }
    }
    if (formId) {
      rememberDimension(this.context, formId, dim)
      syncWidgetFromExtension(this.context, formId, dim).catch(() => {})
    }
    return formBindingData.createFormBindingData(cardData(initial, dim))
  }

  onCastToNormalForm(formId: string): void {
    const dim = readDimension(this.context, formId)
    syncWidgetFromExtension(this.context, formId, dim).catch(() => {})
  }

  onUpdateForm(formId: string): void {
    const dim = readDimension(this.context, formId)
    syncWidgetFromExtension(this.context, formId, dim).catch(() => {})
  }

  onRemoveForm(formId: string): void {
    forgetDimension(this.context, formId)
  }

  onAcquireFormState(_want: Want): formInfo.FormState {
    return formInfo.FormState.READY
  }
}
