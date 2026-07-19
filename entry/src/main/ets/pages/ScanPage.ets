import { customScan, scanBarcode, scanCore } from '@kit.ScanKit';
import { BusinessError } from '@kit.BasicServicesKit';
import router from '@ohos.router';

// 二维码配置接口
interface QRCodeConfig {
  type: string;
  ip: string;
  port: number;
}

@Entry
@Component
struct ScanPage {
  @State cameraWidth: number = 1080;
  @State cameraHeight: number = 1920;
  @State isFlashOn: boolean = false;
  @State scanResult: string = '';
  @State showManualConnectDialog: boolean = false;
  @State ipAddress: string = '';
  @State portNumber: string = '';

  private xComponentController: XComponentController = new XComponentController();
  private isScanning: boolean = false;

  aboutToAppear(): void {
    // 初始化自定义扫码
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.ALL],
      enableMultiMode: false,
      enableAlbum: true
    };
    try {
      customScan.init(options);
      console.info('[ScanPage] customScan init success');
    } catch (err) {
      console.error('[ScanPage] customScan init failed: ' + JSON.stringify(err));
    }
  }

  aboutToDisappear(): void {
    this.stopScan();
  }

  // 停止扫码并释放资源
  private stopScan(): void {
    try {
      customScan.stop();
      console.info('[ScanPage] customScan stopped');
    } catch (err) {
      console.error('[ScanPage] stop failed: ' + JSON.stringify(err));
    }
    try {
      customScan.release();
      console.info('[ScanPage] customScan released');
    } catch (err) {
      console.error('[ScanPage] release failed: ' + JSON.stringify(err));
    }
  }

  // 扫码结果回调
  private scanCallback = (err: BusinessError, result: scanBarcode.ScanResult[]): void => {
    if (err) {
      console.error('[ScanPage] Scan error: ' + JSON.stringify(err));
      return;
    }
    if (result && result.length > 0) {
      const scannedValue = result[0].originalValue;
      console.info('[ScanPage] Scan success: ' + scannedValue);
      // 停止扫码
      this.stopScan();
      // 保存结果到 AppStorage
      AppStorage.setOrCreate<string>('scanResult', scannedValue);
      // 返回上一页
      router.back();
    }
  };

  // 切换闪光灯
  private toggleFlash(): void {
    try {
      if (this.isFlashOn) {
        customScan.closeFlashLight();
        this.isFlashOn = false;
      } else {
        customScan.openFlashLight();
        this.isFlashOn = true;
      }
    } catch (err) {
      console.error('[ScanPage] Toggle flash failed: ' + JSON.stringify(err));
    }
  }

  // 关闭页面
  private closePage(): void {
    this.stopScan();
    router.back();
  }

  // 启动相机流
  private startCameraStream(): void {
    const surfaceId = this.xComponentController.getXComponentSurfaceId();
    if (!surfaceId) {
      console.error('[ScanPage] surfaceId is empty');
      return;
    }

    const viewControl: customScan.ViewControl = {
      width: this.cameraWidth,
      height: this.cameraHeight,
      surfaceId: surfaceId
    };

    try {
      customScan.start(viewControl, this.scanCallback);
      this.isScanning = true;
      console.info('[ScanPage] customScan started');
    } catch (err) {
      console.error('[ScanPage] customScan start failed: ' + JSON.stringify(err));
    }
  }

  build() {
    Stack() {
      // 相机预览
      XComponent({
        id: 'scanCamera',
        type: XComponentType.SURFACE,
        controller: this.xComponentController
      })
        .width('100%')
        .height('100%')
        .onLoad(() => {
          // 获取窗口尺寸
          this.cameraWidth = 1080;
          this.cameraHeight = 1920;
          // 启动相机流
          this.startCameraStream();
        })

      // 扫描框遮罩
      Column() {
        // 顶部遮罩
        Column()
          .width('100%')
          .height('20%')
          .backgroundColor('rgba(0, 0, 0, 0.5)')

        // 中间区域（扫描框）
        Column() {
          // 手动连接文字（超链接样式）
          Text('不能扫码，手动连接')
            .fontSize(16)
            .fontColor('#007DFF')
            .decoration({ type: TextDecorationType.Underline, color: '#007DFF' })
            .margin({ bottom: 15 })
            .onClick(() => {
              this.showManualConnectDialog = true;
            })
          
          // 扫描框
          Column() {
            // 扫描框边框
            Stack() {
              // 扫描框背景（透明）
              Column()
                .width('100%')
                .height('100%')
                .backgroundColor('transparent')

              // 四个角
              Column() {
                // 左上角
                Row()
                  .width(30)
                  .height(4)
                  .borderRadius(2)
                  .backgroundColor('#FFFFFF')
                  .position({ x: 0, y: 0 })
                Column()
                  .width(4)
                  .height(30)
                  .borderRadius(2)
                  .backgroundColor('#FFFFFF')
                  .position({ x: 0, y: 0 })

                // 右上角
                Row()
                  .width(30)
                  .height(4)
                  .borderRadius(2)
                  .backgroundColor('#FFFFFF')
                  .position({ x: '100%', y: 0 })
                  .translate({ x: -30 })
                Column()
                  .width(4)
                  .height(30)
                  .borderRadius(2)
                  .backgroundColor('#FFFFFF')
                  .position({ x: '100%', y: 0 })
                  .translate({ x: -4 })

                // 左下角
                Row()
                  .width(30)
                  .height(4)
                  .borderRadius(2)
                  .backgroundColor('#FFFFFF')
                  .position({ x: 0, y: '100%' })
                  .translate({ y: -4 })
                Column()
                  .width(4)
                  .height(30)
                  .borderRadius(2)
                  .backgroundColor('#FFFFFF')
                  .position({ x: 0, y: '100%' })
                  .translate({ y: -30 })

                // 右下角
                Row()
                  .width(30)
                  .height(4)
                  .borderRadius(2)
                  .backgroundColor('#FFFFFF')
                  .position({ x: '100%', y: '100%' })
                  .translate({ x: -30, y: -4 })
                Column()
                  .width(4)
                  .height(30)
                  .borderRadius(2)
                  .backgroundColor('#FFFFFF')
                  .position({ x: '100%', y: '100%' })
                  .translate({ x: -4, y: -30 })
              }
              .width('100%')
              .height('100%')
            }
            .width('100%')
            .height('100%')
            .borderWidth(1)
            .borderColor('rgba(255, 255, 255, 0.3)')
          }
          .width('70%')
          .aspectRatio(1) // 保持正方形
        }
        .width('100%')
        .height('60%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)

        // 底部遮罩
        Column()
          .width('100%')
          .height('20%')
          .backgroundColor('rgba(0, 0, 0, 0.5)')
      }
      .width('100%')
      .height('100%')

      // 顶部工具栏
      Row() {
        // 左边占位（与右边关闭按钮宽度相同）
        Column()
          .width(36)
          .height(36)

        // 标题
        Text('扫描二维码')
          .fontColor(Color.White)
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)

        // 关闭按钮（右边）
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(20)
            .fontColor([Color.White])
        }
        .width(36)
        .height(36)
        .backgroundColor('rgba(255, 255, 255, 0.2)')
        .onClick(() => {
          this.closePage();
        })
      }
      .width('100%')
      .height(56)
      .padding({ left: 16, right: 16 })
      .position({ x: 0, y: 0 })

      // 底部工具栏 - 闪光灯按钮（右下角）
      Column() {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph(this.isFlashOn ? $r('sys.symbol.flashlight_on_fill') : $r('sys.symbol.flashlight_off'))
            .fontSize(24)
            .fontColor([Color.White])
        }
        .width(50)
        .height(50)
        .backgroundColor(this.isFlashOn ? 'rgba(255, 200, 0, 0.8)' : 'rgba(255, 255, 255, 0.2)')
        .onClick(() => {
          this.toggleFlash();
        })

        Text('闪光灯')
          .fontColor(Color.White)
          .fontSize(12)
          .margin({ top: 8 })
      }
      .position({ x: '100%', y: '100%' })
      .translate({ x: -70, y: -120 })

      // 手动连接对话框
      if (this.showManualConnectDialog) {
        Column() {
          // 遮罩层
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('rgba(0, 0, 0, 0.5)')
            .onClick(() => {
              this.showManualConnectDialog = false;
            })

          // 对话框内容
          Column() {
            Text('手动连接')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .margin({ bottom: 20 })

            // IP地址输入
            Column() {
              Text('IP地址')
                .fontSize(14)
                .fontColor('#666666')
                .margin({ bottom: 8 })
              TextInput({ placeholder: '请输入IP地址', text: this.ipAddress })
                .width('100%')
                .height(45)
                .backgroundColor('#F5F5F5')
                .borderRadius(8)
                .onChange((value: string) => {
                  this.ipAddress = value;
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .margin({ bottom: 20 })

            // 端口号输入
            Column() {
              Text('端口号')
                .fontSize(14)
                .fontColor('#666666')
                .margin({ bottom: 8 })
              TextInput({ placeholder: '请输入端口号', text: this.portNumber })
                .width('100%')
                .height(45)
                .backgroundColor('#F5F5F5')
                .borderRadius(8)
                .type(InputType.Number)
                .onChange((value: string) => {
                  this.portNumber = value;
                })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .margin({ bottom: 30 })

            // 按钮区域
            Row() {
              Button('取消')
                .width('45%')
                .height(45)
                .backgroundColor('#E0E0E0')
                .fontColor('#333333')
                .onClick(() => {
                  this.showManualConnectDialog = false;
                  this.ipAddress = '';
                  this.portNumber = '';
                })

              Button('连接')
                .width('45%')
                .height(45)
                .backgroundColor('#007DFF')
                .onClick(() => {
                  // 验证输入
                  if (!this.ipAddress || !this.portNumber) {
                    console.error('[ScanPage] IP or Port is empty');
                    return;
                  }
                  
                  console.info(`[ScanPage] Manual connect to ${this.ipAddress}:${this.portNumber}`);
                  
                  // 直接保存IP和端口到 AppStorage
                  AppStorage.setOrCreate<string>('manualConnectIP', this.ipAddress);
                  AppStorage.setOrCreate<number>('manualConnectPort', parseInt(this.portNumber));
                  
                  // 关闭对话框并返回
                  this.showManualConnectDialog = false;
                  this.stopScan();
                  router.back();
                })
            }
            .width('100%')
            .justifyContent(FlexAlign.SpaceBetween)
          }
          .width('80%')
          .padding(25)
          .backgroundColor(Color.White)
          .borderRadius(15)
          .position({ x: '50%', y: '50%' })
          .translate({ x: '-50%', y: '-50%' })
        }
        .width('100%')
        .height('100%')
        .position({ x: 0, y: 0 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }
}
