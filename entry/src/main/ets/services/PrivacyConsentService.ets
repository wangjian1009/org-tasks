import { common, Context } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { PreferencesStore } from './PreferencesStore'

const STORE = 'org_tasks_privacy'
const VERSION_KEY = 'acceptedPolicyVersion'
const POLICY_VERSION = 1
const POLICY_URL = 'https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2092431351088207104'

export class PrivacyConsentService {
  private static writing: Promise<void> | undefined = undefined
  private static acceptedInProcess = false

  static async accepted(context: Context, refresh: boolean = false): Promise<boolean> {
    if (PrivacyConsentService.writing) await PrivacyConsentService.writing.catch((): void => {})
    if (PrivacyConsentService.acceptedInProcess) return true
    try {
      if (refresh) await preferences.removePreferencesFromCache(context, STORE)
      const store = await PreferencesStore.open(context, STORE)
      return await store.get(VERSION_KEY, 0) === POLICY_VERSION
    } catch (_) {
      return false
    }
  }

  static accept(context: Context): Promise<void> {
    if (PrivacyConsentService.writing) return PrivacyConsentService.writing
    PrivacyConsentService.writing = PrivacyConsentService.save(context).finally((): void => {
      PrivacyConsentService.writing = undefined
    })
    return PrivacyConsentService.writing
  }

  private static async save(context: Context): Promise<void> {
    const store = await PreferencesStore.open(context, STORE)
    const previous = await store.get(VERSION_KEY, 0)
    try {
      await store.put(VERSION_KEY, POLICY_VERSION)
      await store.flush()
      PrivacyConsentService.acceptedInProcess = true
    } catch (error) {
      try { await store.put(VERSION_KEY, previous); await store.flush() }
      catch (_) { console.error('恢复隐私同意记录失败') }
      throw error as Error
    }
  }

  static async openPolicy(context: common.UIAbilityContext | common.UIExtensionContext): Promise<void> {
    await context.openLink(POLICY_URL, { appLinkingOnly: false })
  }
}

export class PrivacyConsentActions {
  readonly accept: () => void
  readonly decline: () => void

  constructor(accept: () => void, decline: () => void) {
    this.accept = accept
    this.decline = decline
  }
}

export function privacyStorage(accepted: () => void, declined: () => void): LocalStorage {
  const storage = new LocalStorage()
  storage.setOrCreate('privacyActions', new PrivacyConsentActions(accepted, declined))
  return storage
}
