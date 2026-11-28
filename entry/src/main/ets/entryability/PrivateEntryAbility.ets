import { AbilityConstant, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import EntryAbility from './EntryAbility'
import { PagePath } from '../services/PagePath'
import { HttpApiService } from '../../../private/ets/services/HttpApiService'

const TEST_ENTRY_PAGES: string[] = ['pages/Inbox', 'pages/Today', 'pages/Planned', 'pages/Waiting',
  'pages/Anytime', 'pages/Someday', 'pages/Memo', 'pages/Logbook', 'pages/Trash', 'pages/Files']

export default class PrivateEntryAbility extends EntryAbility {
  private httpRequested: boolean | undefined = undefined
  private ready = false

  async onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): Promise<void> {
    this.readHttpRequest(want)
    await super.onCreate(want, launchParam)
  }

  protected applicationReady(): void {
    this.ready = true
    if (this.httpRequested === true) this.startHttpApi()
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    const requested = this.readHttpRequest(want)
    if (this.ready && requested === true) this.startHttpApi()
    else if (this.ready && requested === false) this.stopHttpApi()
    super.onNewWant(want, launchParam)
  }

  private readHttpRequest(want: Want): boolean | undefined {
    const value = want.parameters?.httpApiEnabled
    if (typeof value !== 'boolean') return undefined
    this.httpRequested = value
    return value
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
    if (this.ready) this.stopHttpApi()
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
