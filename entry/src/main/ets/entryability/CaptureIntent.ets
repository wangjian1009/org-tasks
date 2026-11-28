import { localizedText } from '../ui/LocalizedText'
import { InsightIntentEntry, InsightIntentEntryExecutor, application, insightIntent } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { PrivacyConsentService } from '../services/PrivacyConsentService'
import { CaptureRequest, captureTitle } from '../services/CaptureInput'

@InsightIntentEntry({
  intentName: 'CaptureInboxTitle', domain: 'Tasks', intentVersion: '1.0.0',
  displayName: '记到我的待办', displayDescription: '只需一个标题，保存到我的待办。',
  llmDescription: '捕捉用户说出的标题，打开我的待办确认界面，由用户确认保存。保留原话，不提取日期、标签或优先级。',
  keywords: ['我的待办', '创建任务', '记一条', '快速捕捉'],
  parameters: {
    '$schema': 'http://json-schema.org/draft-07/schema#', type: 'object', title: 'Capture title schema',
    properties: { title: { type: 'string', description: '需要记入我的待办的完整标题', minLength: 1 } },
    required: ['title'], additionalProperties: false
  },
  result: {
    '$schema': 'http://json-schema.org/draft-07/schema#', type: 'object',
    properties: { code: { type: 'number' }, result: { type: 'string' } },
    required: ['code', 'result'], additionalProperties: false
  },
  // 前台意图必须绑定实际显示捕捉页面的 Ability，由 windowStage 直接加载页面。
  abilityName: 'CaptureAbility', executeMode: [insightIntent.ExecuteMode.UI_ABILITY_FOREGROUND]
})
export default class CaptureIntent extends InsightIntentEntryExecutor<string> {
  title: string = ''

  async onExecute(): Promise<insightIntent.IntentResult<string>> {
    try {
      if (!await PrivacyConsentService.accepted(application.getApplicationContext())) {
        return { code: 1, result: localizedText($r('app.string.privacy_consent_required')) }
      }
      const title = captureTitle(this.title)
      // 官方前台意图流程在绑定 Ability 的 onWindowStageCreate 后调用 onExecute。
      // 在同一 Ability 的 AppStorage 中写入请求，再由其 WindowStage 显示捕捉页面。
      const request: CaptureRequest = { id: util.generateRandomUUID(), title, voice: false }
      AppStorage.setOrCreate('captureVisible', true)
      AppStorage.setOrCreate('captureRequest', request)
      if (!this.windowStage) return { code: 1, result: localizedText($r('app.string.text_could_not_open_org_tasks_capture_window')) }
      await this.windowStage.loadContent('pages/Capture')
      console.info(`小艺捕捉意图已打开确认窗口，标题长度：${title.length}`)
      return { code: 0, result: localizedText($r('app.string.text_please_confirm_the_title_and_save_it')) }
    } catch (error) {
      console.error(`小艺捕捉意图启动透明窗口失败：${JSON.stringify(error)}`)
      return { code: 1, result: localizedText($r('app.string.text_could_not_open_org_tasks_capture_window')) }
    }
  }
}
