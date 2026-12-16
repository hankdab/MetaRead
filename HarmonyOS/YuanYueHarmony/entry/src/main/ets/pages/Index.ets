import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { chooseBooks, LOCAL_PAGE, localResponse } from './LocalReader';
import { webview } from '@kit.ArkWeb';

@Entry
@Component
struct Index {
  private shelf: webview.WebviewController = new webview.WebviewController();
  private backPending: boolean = false;
  @State private serverOpen: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  @State private serverUrl: string = '';
  @State private addressDraft: string = '';
  @State private loadProgress: number = 8;
  @State private isLoading: boolean = true;
  @State private errorMessage: string = '';
  @State private showAddressPanel: boolean = false;
  @State private showLaunchCover: boolean = false;

  private openServer(): void {
    if (!this.serverUrl) {
      this.addressDraft = '';
      this.showAddressPanel = true;
      return;
    }
    this.startServer();
  }

  private startServer(): void {
    this.isLoading = true;
    this.loadProgress = 8;
    this.errorMessage = '';
    this.showLaunchCover = true;
    this.serverOpen = true;
    setTimeout(() => {
      this.showLaunchCover = false;
    }, 850);
  }

  private closeServer(): void {
    this.showAddressPanel = false;
    this.serverOpen = false;
    this.showLaunchCover = false;
    this.errorMessage = '';
  }

  onBackPress(): boolean {
    if (this.showAddressPanel) {
      this.showAddressPanel = false;
    } else if (this.serverOpen) {
      try {
        if (!this.errorMessage && this.controller.accessBackward()) {
          this.controller.backward();
          return true;
        }
      } catch {
        // The controller may still be attaching.
      }
      this.closeServer();
    } else if (!this.backPending) {
      this.handleShelfBack();
    }
    return true;
  }

  private async handleShelfBack(): Promise<void> {
    this.backPending = true;
    let handled = false;
    try {
      handled = await this.shelf.runJavaScript('Boolean(window.YuanYueBack?.())') === 'true';
    } catch {
      // The reader may still be starting up.
    } finally {
      this.backPending = false;
    }
    if (!handled && !this.serverOpen) {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      try {
        await context.moveAbilityToBackground();
      } catch {
        hilog.warn(0x0001, 'YuanYue', 'Unable to move reader to background');
      }
    }
  }

  build() {
    Stack() {
      Web({ src: LOCAL_PAGE, controller: this.shelf })
        .width('100%')
        .height('100%')
        .backgroundColor('#EDEBE6')
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .databaseAccess(true)
        .fileAccess(false)
        .zoomAccess(false)
        .onInterceptRequest((event) => {
          return localResponse(this.getUIContext().getHostContext() as common.Context, event.request.getRequestUrl());
        })
        .onLoadIntercept((event) => {
          const target = event.data.getRequestUrl();
          if (!event.data.isMainFrame()) {
            return false;
          }
          if (target === 'yuanyue://server' || target === 'yuanyue://server/') {
            this.openServer();
          }
          return target.split('#')[0] !== LOCAL_PAGE;
        })
        .onShowFileSelector((event) => {
          chooseBooks(this.getUIContext().getHostContext() as common.Context, event.result);
          return true;
        })
        .visibility(this.serverOpen ? Visibility.Hidden : Visibility.Visible)

      if (this.serverOpen) {
        this.serverReader()
      } else if (this.showAddressPanel) {
        this.addressPanel()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#EDEBE6')
  }

  @Builder
  private serverReader() {
    Stack() {
      Column() {
        this.readerChrome()

        if (this.isLoading) {
          Progress({
            value: Math.max(4, this.loadProgress),
            total: 100,
            type: ProgressType.Linear
          })
            .height(3)
            .color('#D9C48C')
            .backgroundColor('#263B37')
            .width('100%')
        }

        Web({
          src: this.serverUrl,
          controller: this.controller
        })
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .onlineImageAccess(true)
          .fileAccess(false)
          .onLoadIntercept((event) => {
            const url = event.data.getRequestUrl();
            return !/^https?:\/\//i.test(url);
          })
          .onShowFileSelector((event) => {
            event.result.handleFileList([]);
            return true;
          })
          .zoomAccess(false)
          .onPageBegin(() => {
            this.isLoading = true;
            this.errorMessage = '';
            this.loadProgress = 12;
          })
          .onProgressChange((event) => {
            this.loadProgress = event.newProgress;
          })
          .onPageEnd(() => {
            this.loadProgress = 100;
            setTimeout(() => {
              this.isLoading = false;
            }, 180);
          })
          .onErrorReceive((event) => {
            if (!event.request.isMainFrame()) {
              return;
            }
            this.isLoading = false;
            this.errorMessage = '服务器暂时无法访问';
          })
          .layoutWeight(1)
          .width('100%')
      }
        .width('100%')
        .height('100%')
        .backgroundColor('#111C1A')

      if (this.errorMessage.length > 0) {
        this.errorOverlay()
      }

      if (this.showAddressPanel) {
        this.addressPanel()
      }

      if (this.showLaunchCover) {
        this.launchCover()
      }
    }
      .width('100%')
      .height('100%')
      .backgroundColor('#111C1A')
  }

  @Builder
  private readerChrome() {
    Row() {
      Button('书架')
        .fontSize(13)
        .height(36)
        .backgroundColor('#2C403B')
        .fontColor('#F2EBD9')
        .onClick(() => this.closeServer())

      Column() {
        Text('元阅')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#F2EBD9')
        Text(this.shortAddress)
          .fontSize(11)
          .fontColor('#AAB8B2')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .padding({ left: 10 })

      Button('刷新')
        .fontSize(13)
        .fontColor('#F2EBD9')
        .backgroundColor('#2C403B')
        .borderRadius(18)
        .height(36)
        .padding({ left: 14, right: 14 })
        .onClick(() => {
          this.controller.refresh();
        })

      Button('地址')
        .fontSize(13)
        .fontColor('#14201D')
        .backgroundColor('#D9C48C')
        .borderRadius(18)
        .height(36)
        .padding({ left: 14, right: 14 })
        .margin({ left: 8 })
        .onClick(() => {
          this.addressDraft = this.serverUrl;
          this.showAddressPanel = true;
        })
    }
      .height(62)
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .backgroundColor('#182825')
      .width('100%')
  }

  @Builder
  private errorOverlay() {
    Column() {
      Image($r('app.media.loading_hero'))
        .width(168)
        .height(168)
        .objectFit(ImageFit.Contain)
        .opacity(0.86)

      Text(this.errorMessage)
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor('#F2EBD9')
        .margin({ top: 12 })

      Text(this.serverUrl)
        .fontSize(12)
        .fontColor('#AAB8B2')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .margin({ top: 8, left: 28, right: 28 })

      Button('返回书架')
        .backgroundColor('#2C403B')
        .margin({ top: 16 })
        .onClick(() => this.closeServer())

      Row() {
        Button('重试')
          .fontSize(15)
          .fontColor('#14201D')
          .backgroundColor('#D9C48C')
          .borderRadius(20)
          .height(42)
          .padding({ left: 24, right: 24 })
          .onClick(() => {
            this.errorMessage = '';
            this.isLoading = true;
            this.controller.refresh();
          })

        Button('改地址')
          .fontSize(15)
          .fontColor('#F2EBD9')
          .backgroundColor('#2C403B')
          .borderRadius(20)
          .height(42)
          .padding({ left: 24, right: 24 })
          .margin({ left: 12 })
          .onClick(() => {
            this.addressDraft = this.serverUrl;
            this.showAddressPanel = true;
          })
      }
        .margin({ top: 18 })
    }
      .justifyContent(FlexAlign.Center)
      .width('100%')
      .height('100%')
      .backgroundColor('#111C1AF0')
  }

  @Builder
  private addressPanel() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#00000066')
        .onClick(() => {
          this.showAddressPanel = false;
        })

      Column() {
        Row() {
          Text('阅读服务器')
            .fontSize(20)
            .fontWeight(FontWeight.Medium)
            .fontColor('#F2EBD9')
            .layoutWeight(1)

          Button('关闭')
            .fontSize(13)
            .fontColor('#AAB8B2')
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.showAddressPanel = false;
            })
        }

        TextInput({
          text: this.addressDraft,
          placeholder: '请输入服务器地址，如 https://example.com/'
        })
          .height(48)
          .fontSize(15)
          .fontColor('#F2EBD9')
          .placeholderColor('#72827D')
          .backgroundColor('#223530')
          .borderRadius(10)
          .padding({ left: 12, right: 12 })
          .margin({ top: 18 })
          .onChange((value: string) => {
            this.addressDraft = value.trim();
          })

        Row() {
          Button('清空输入')
            .fontSize(14)
            .fontColor('#F2EBD9')
            .backgroundColor('#2C403B')
            .borderRadius(20)
            .height(42)
            .padding({ left: 18, right: 18 })
            .onClick(() => {
              this.addressDraft = '';
            })

          Blank()

          Button('连接')
            .enabled(this.normalizedAddress(this.addressDraft).length > 0)
            .fontSize(15)
            .fontColor('#14201D')
            .backgroundColor('#D9C48C')
            .borderRadius(20)
            .height(42)
            .padding({ left: 28, right: 28 })
            .onClick(() => {
              this.applyAddress();
            })
        }
          .width('100%')
          .margin({ top: 18 })
      }
        .width('100%')
        .padding({ left: 20, right: 20, top: 22, bottom: 30 })
        .backgroundColor('#182825')
        .borderRadius({ topLeft: 22, topRight: 22 })
    }
      .width('100%')
      .height('100%')
  }

  @Builder
  private launchCover() {
    Column() {
      Image($r('app.media.loading_hero'))
        .width(220)
        .height(220)
        .objectFit(ImageFit.Contain)

      Progress({
        value: 42,
        total: 100,
        type: ProgressType.Ring
      })
        .width(34)
        .height(34)
        .color('#D9C48C')
        .margin({ top: 18 })
    }
      .justifyContent(FlexAlign.Center)
      .width('100%')
      .height('100%')
      .backgroundColor('#111C1A')
      .opacity(0.98)
  }

  private get shortAddress(): string {
    return this.serverUrl.replace('http://', '').replace('https://', '');
  }

  private applyAddress(): void {
    const normalized = this.normalizedAddress(this.addressDraft);
    if (normalized.length === 0) {
      return;
    }
    if (normalized === this.serverUrl) {
      try {
        this.controller.refresh();
      } catch {
        this.closeServer();
        return;
      }
    }
    this.serverUrl = normalized;
    this.addressDraft = normalized;
    this.errorMessage = '';
    this.isLoading = true;
    this.loadProgress = 8;
    this.showAddressPanel = false;
    if (!this.serverOpen) {
      this.startServer();
    }
  }

  private normalizedAddress(value: string): string {
    let next = value.trim();
    if (next.length === 0) {
      return '';
    }
    if (!/^https?:\/\//i.test(next)) {
      if (next.includes('://')) {
        return '';
      }
      next = `http://${next}`;
    }
    if (!/^https?:\/\/[^\s/?#:]+(:\d+)?([/?#]\S*)?$/i.test(next) &&
      !/^https?:\/\/\[[\da-f:]+\](:\d+)?([/?#]\S*)?$/i.test(next)) {
      return '';
    }
    if (!next.endsWith('/') && !next.includes('?') && !next.includes('#')) {
      next += '/';
    }
    return next;
  }
}
