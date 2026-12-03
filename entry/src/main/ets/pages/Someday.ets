import { TaskPageContent } from '../components/TaskPageContent'
import { TaskLongPressAction } from '../ui/TaskActionPresentation'
import { PageNavigator } from '../services/PageNavigator'

@Entry({ useSharedStorage: true })
@Component
struct Someday {
  onBackPress(): boolean { PageNavigator.shared.back(this.getUIContext()); return true }

  build() {
    Stack() {
      TaskPageContent({ view: 'someday', pageRoute: 'pages/Someday',
        longPressActions: [TaskLongPressAction.Share, TaskLongPressAction.Copy] })
    }
  }
}
