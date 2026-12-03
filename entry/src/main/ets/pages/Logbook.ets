import { TaskPageContent } from '../components/TaskPageContent'
import { TaskLongPressAction } from '../ui/TaskActionPresentation'
import { PageNavigator } from '../services/PageNavigator'

@Entry({ useSharedStorage: true })
@Component
struct Logbook {
  onBackPress(): boolean { PageNavigator.shared.back(this.getUIContext()); return true }

  build() {
    Stack() {
      TaskPageContent({ view: 'logbook', pageRoute: 'pages/Logbook',
        longPressActions: [TaskLongPressAction.Share, TaskLongPressAction.Copy] })
    }
  }
}
