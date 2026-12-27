import { Want } from '@kit.AbilityKit'
import { FormExtensionAbility, formBindingData, formInfo, formProvider } from '@kit.FormKit'
import { cardData, forgetDimension, readDimension, readSummary, rememberDimension } from './WidgetData'

export default class AimoFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const dimParam = want?.parameters?.[formInfo.FormParam.DIMENSION_KEY]
    const idParam = want?.parameters?.[formInfo.FormParam.IDENTITY_KEY]
    const dim = typeof dimParam === 'number' && dimParam >= 2 ? dimParam : 3
    if (typeof idParam === 'string' && idParam) {
      rememberDimension(this.context, idParam, dim)
    }
    return formBindingData.createFormBindingData(cardData(readSummary(this.context), dim))
  }

  // At midnight expire yesterday's previews and links, without unlocking a
  // session or requesting private notes from a background extension.
  onUpdateForm(formId: string): void {
    const dim = readDimension(this.context, formId)
    const data = formBindingData.createFormBindingData(cardData(readSummary(this.context), dim))
    formProvider.updateForm(formId, data).catch(() => {})
  }

  onRemoveForm(formId: string): void {
    forgetDimension(this.context, formId)
  }

  onAcquireFormState(_want: Want): formInfo.FormState {
    return formInfo.FormState.READY
  }
}
