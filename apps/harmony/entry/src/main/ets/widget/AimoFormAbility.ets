import { Want } from '@kit.AbilityKit'
import { FormExtensionAbility, formBindingData, formInfo, formProvider } from '@kit.FormKit'
import { cardData, readSummary } from './WidgetData'

export default class AimoFormAbility extends FormExtensionAbility {
  onAddForm(_want: Want): formBindingData.FormBindingData {
    return formBindingData.createFormBindingData(cardData(readSummary(this.context)))
  }

  // At midnight expire yesterday's links and counts, without unlocking a
  // session or requesting private notes from a background extension.
  onUpdateForm(formId: string): void {
    const data = formBindingData.createFormBindingData(cardData(readSummary(this.context)))
    formProvider.updateForm(formId, data).catch(() => {})
  }

  onAcquireFormState(_want: Want): formInfo.FormState {
    return formInfo.FormState.READY
  }
}
