import { common, Context } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'

const POLICY_URL = 'https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2095285578424654592'
const LEGACY_CONSENT_STORE = 'org_tasks_privacy'

export class PrivacyPolicyService {
  static async open(context: common.UIAbilityContext | common.UIExtensionContext): Promise<void> {
    await context.openLink(POLICY_URL, { appLinkingOnly: false })
  }

  static async removeLegacyConsent(context: Context): Promise<void> {
    try { await preferences.deletePreferences(context, LEGACY_CONSENT_STORE) }
    catch (_) { /* 记录缺失或清理失败都不影响启动。 */ }
  }
}
