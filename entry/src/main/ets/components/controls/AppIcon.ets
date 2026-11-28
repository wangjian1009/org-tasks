@Component
export struct AppIcon {
  @Prop @Watch('sourceChanged') systemIcon: Resource | undefined = undefined
  @Prop @Watch('sourceChanged') bundledIcon: string = ''
  @Prop fallback: Resource = $r('app.media.ui_link_app')
  @Prop iconSize: number = 36
  @Prop radius: number = 8
  @Prop dimmed: boolean = false
  @State source: Resource | undefined = undefined

  aboutToAppear(): void {
    this.sourceChanged()
  }

  private sourceChanged(): void {
    this.source = this.systemIcon ?? this.availableBundledIcon()
  }

  private availableBundledIcon(): Resource | undefined {
    if (!this.bundledIcon) return undefined
    const slash = this.bundledIcon.lastIndexOf('/')
    const directory = this.bundledIcon.substring(0, slash)
    const name = this.bundledIcon.substring(slash + 1)
    try {
      const context = this.getUIContext().getHostContext()
      const entries = context?.resourceManager.getRawFileListSync(directory)
      return entries?.includes(name) ? $rawfile(this.bundledIcon) : undefined
    } catch (_) {
      return undefined
    }
  }

  build() {
    Image(this.source ?? this.fallback)
      .width(this.iconSize).height(this.iconSize).objectFit(ImageFit.Contain).borderRadius(this.radius)
      .grayscale(this.dimmed ? 1 : 0).opacity(this.dimmed ? 0.5 : 1).accessibilityLevel('no')
      .onError((): void => {
        if (this.source) this.source = undefined
      })
  }
}
