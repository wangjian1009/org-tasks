import { AbilityConstant, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import EntryAbility from './EntryAbility'
import { PagePath } from '../services/PagePath'
import { HttpApiService } from '../../../private/ets/services/HttpApiService'

const TEST_ENTRY_PAGES: string[] = ['pages/Inbox', 'pages/Today', 'pages/Planned', 'pages/Waiting',
  'pages/Anytime', 'pages/Someday', 'pages/Memo', 'pages/Logbook', 'pages/Trash', 'pages/Files']

export default class PrivateEntryAbility extends EntryAbility {
  async onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): Promise<void> {
    await super.onCreate(want, launchParam)
    if (want.parameters?.httpApiEnabled === true) this.startHttpApi()
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (want.parameters?.httpApiEnabled === true) this.startHttpApi()
    else if (want.parameters?.httpApiEnabled === false) this.stopHttpApi()
    super.onNewWant(want, launchParam)
  }

  protected destination(want: Want): PagePath | undefined {
    const parameters = want.parameters
    if (parameters?.httpApiEnabled === true && typeof parameters.httpApiPage === 'string') {
      if (!TEST_ENTRY_PAGES.includes(parameters.httpApiPage)) return undefined
      return new PagePath([{ url: parameters.httpApiPage }])
    }
    return super.destination(want)
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    HttpApiService.attachWindow(stage)
    await super.onWindowStageCreate(stage)
  }

  onDestroy(): void {
    HttpApiService.attachWindow(undefined)
    this.stopHttpApi()
    super.onDestroy()
  }

  private startHttpApi(): void {
    HttpApiService.start(this.context).catch((error: Error): void => {
      console.error(`启动 HTTP 接口失败：${error.message}`)
    })
  }

  private stopHttpApi(): void {
    HttpApiService.stop().catch((): void => { console.error('停止 HTTP 接口失败') })
  }
}
