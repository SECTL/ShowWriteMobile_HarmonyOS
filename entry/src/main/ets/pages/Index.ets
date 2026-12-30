import { camera } from '@kit.CameraKit';
import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { abilityAccessCtrl, common, Permissions, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { display } from '@kit.ArkUI';
import { dataSharePredicates } from '@kit.ArkData';
import { socket } from '@kit.NetworkKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import router from '@ohos.router';

// 二维码配置接口
interface QRCodeConfig {
  type: string;
  ip: string;
  port: number;
}

// 设备信息接口
interface DeviceData {
  manufacturer: string;
  model: string;
}

@Entry
@Component
struct Index {
  private xComponentController: XComponentController = new XComponentController();
  private surfaceId: string = '';
  private cameraManager: camera.CameraManager | null = null;
  private cameraInput: camera.CameraInput | null = null;
  private previewOutput: camera.PreviewOutput | null = null;
  private photoOutput: camera.PhotoOutput | null = null;
  private captureSession: camera.PhotoSession | null = null;

  @State isCameraReady: boolean = false;
  @State hasPermission: boolean = false;
  @State windowWidth: number = 0;
  @State windowHeight: number = 0;
  private isCameraInitialized: boolean = false; // 摄像头是否已初始化
  private needReinitCamera: boolean = false; // 是否需要重新初始化摄像头

  // 照片相关状态
  @State latestPhotoThumbnail: image.PixelMap | null = null;
  @State photoList: photoAccessHelper.PhotoAsset[] = [];
  @State sessionPhotoUris: string[] = []; // 当前会话的照片URI列表
  @State isPhotoPanelVisible: boolean = false;

  // 扫码相关状态
  @State scannedResult: string = '';
  @State isScanning: boolean = false;

  // 网络连接相关状态
  @State isConnected: boolean = false;
  @State connectionStatus: string = '未连接';
  @State serverIP: string = '';
  @State serverPort: number = 0;
  @State pcDeviceInfo: string = '';

  // TCP Socket
  private tcpSocket: socket.TCPSocket | null = null;
  private heartbeatTimer: number = -1;

  async aboutToAppear(): Promise<void> {
    await this.requestPermissions();
  }

  aboutToDisappear(): void {
    if (this.captureSession) {
      try {
        this.captureSession.stop();
      } catch (err) {
        console.error('Stop capture session failed: ' + JSON.stringify(err));
      }
    }
  }

  onPageShow(): void {
    const scanResult = AppStorage.get<string>('scanResult');
    if (scanResult) {
      console.info('Received scan result: ' + scanResult);
      AppStorage.setOrCreate<string>('scanResult', '');
      this.parseQRCodeAndConnect(scanResult);
    }

    const manualIP = AppStorage.get<string>('manualConnectIP');
    const manualPort = AppStorage.get<number>('manualConnectPort');
    if (manualIP && manualPort) {
      console.info(`[Index] Manual connect to ${manualIP}:${manualPort}`);
      AppStorage.setOrCreate<string>('manualConnectIP', '');
      AppStorage.setOrCreate<number>('manualConnectPort', 0);
      this.serverIP = manualIP;
      this.serverPort = manualPort;
      this.connectToServer();
    }

    if (this.needReinitCamera && this.surfaceId) {
      console.info('Re-initializing camera after scan page...');
      this.needReinitCamera = false;
      this.initCamera(this.surfaceId);
      return;
    }

    if (this.isCameraInitialized && this.captureSession) {
      try {
        this.captureSession.start();
        this.isCameraReady = true;
        console.info('Camera session restarted');
      } catch (err) {
        console.error('Restart camera session failed: ' + JSON.stringify(err));
        if (this.surfaceId) {
          this.initCamera(this.surfaceId);
        }
      }
    } else if (!this.isCameraInitialized && this.surfaceId) {
      console.info('Camera not initialized, re-initializing...');
      this.initCamera(this.surfaceId);
    }
  }

  private async requestPermissions(): Promise<void> {
    const permissions: Permissions[] = [
      'ohos.permission.CAMERA',
      'ohos.permission.WRITE_IMAGEVIDEO',
      'ohos.permission.READ_IMAGEVIDEO'
    ];
    const atManager = abilityAccessCtrl.createAtManager();
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const result = await atManager.requestPermissionsFromUser(context, permissions);
      let allGranted = true;
      for (let i = 0; i < result.authResults.length; i++) {
        if (result.authResults[i] !== 0) {
          console.error(`Permission ${permissions[i]} denied`);
          allGranted = false;
        }
      }
      if (allGranted) {
        this.hasPermission = true;
      }
    } catch (err) {
      console.error('Request permissions failed: ' + JSON.stringify(err));
    }
  }

  private selectBestPreviewProfile(previewProfiles: camera.Profile[], targetRatio: number): camera.Profile {
    const sortedProfiles = previewProfiles.slice().sort((a, b) => {
      const aPixels = a.size.width * a.size.height;
      const bPixels = b.size.width * b.size.height;
      return bPixels - aPixels;
    });

    let bestProfile = sortedProfiles[0];
    let minDiff = Number.MAX_VALUE;
    for (const profile of sortedProfiles) {
      const profileRatio = profile.size.width / profile.size.height;
      const diff = Math.abs(profileRatio - targetRatio);
      if (diff < minDiff) {
        minDiff = diff;
        bestProfile = profile;
      }
    }
    return bestProfile;
  }

  private async initCamera(surfaceId: string): Promise<void> {
    if (!this.hasPermission) {
      console.error('No camera permission');
      return;
    }
    try {
      this.cameraManager = camera.getCameraManager(getContext(this));
      if (!this.cameraManager) {
        console.error('Failed to get camera manager');
        return;
      }

      const cameras = this.cameraManager.getSupportedCameras();
      if (cameras.length === 0) {
        console.error('No camera found');
        return;
      }
      const cameraDevice = cameras[0];
      this.cameraInput = this.cameraManager.createCameraInput(cameraDevice);
      await this.cameraInput.open();

      const outputCapability = this.cameraManager.getSupportedOutputCapability(cameraDevice);
      const previewProfiles = outputCapability.previewProfiles;
      if (previewProfiles.length === 0) {
        console.error('No preview profile found');
        return;
      }

      const screenRatio = this.windowHeight / this.windowWidth;
      const bestPreviewProfile = this.selectBestPreviewProfile(previewProfiles, screenRatio);

      const photoProfiles = outputCapability.photoProfiles;
      if (photoProfiles.length === 0) {
        console.error('No photo profile found');
        return;
      }

      this.previewOutput = this.cameraManager.createPreviewOutput(bestPreviewProfile, surfaceId);
      this.photoOutput = this.cameraManager.createPhotoOutput(photoProfiles[0]);

      this.photoOutput.on('photoAvailable', (err: BusinessError, photo: camera.Photo): void => {
        if (err) {
          console.error('Photo available error: ' + JSON.stringify(err));
          return;
        }
        this.savePhoto(photo);
      });

      this.captureSession = this.cameraManager.createSession(camera.SceneMode.NORMAL_PHOTO) as camera.PhotoSession;
      this.captureSession.beginConfig();
      this.captureSession.addInput(this.cameraInput);
      this.captureSession.addOutput(this.previewOutput);
      this.captureSession.addOutput(this.photoOutput);
      await this.captureSession.commitConfig();
      await this.captureSession.start();

      this.isCameraReady = true;
      this.isCameraInitialized = true;
      console.info('Camera initialized successfully');
    } catch (err) {
      console.error('Init camera failed: ' + JSON.stringify(err));
    }
  }

  private async savePhoto(photo: camera.Photo): Promise<void> {
    try {
      const imageObj = photo.main;
      const component = await imageObj.getComponent(image.ComponentType.JPEG);
      const phAccessHelper = photoAccessHelper.getPhotoAccessHelper(getContext(this));
      const uri = await phAccessHelper.createAsset(photoAccessHelper.PhotoType.IMAGE, 'jpg');
      const file: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.WRITE_ONLY);
      try {
        await fileIo.write(file.fd, component.byteBuffer);
      } finally {
        await fileIo.close(file);
      }
      imageObj.release();

      this.sessionPhotoUris = [...this.sessionPhotoUris, uri];

      if (this.isPhotoPanelVisible) {
        await this.loadPhotoList();
      }

      // 更新缩略图
      try {
        const fetchOptions: photoAccessHelper.FetchOptions = {
          fetchColumns: [photoAccessHelper.PhotoKeys.URI],
          predicates: new dataSharePredicates.DataSharePredicates()
            .equalTo(photoAccessHelper.PhotoKeys.URI, uri)
        };
        const fetchResult = await phAccessHelper.getAssets(fetchOptions);
        const assets = await fetchResult.getAllObjects();
        if (assets.length > 0) {
          const thumbnail = await assets[0].getThumbnail({ width: 100, height: 100 });
          this.latestPhotoThumbnail = thumbnail;
        }
      } catch (err) {
        console.error('Update thumbnail failed: ' + JSON.stringify(err));
      }

      if (this.isConnected) {
        await this.sendPhoto(component.byteBuffer);
      }
    } catch (err) {
      console.error('Save photo failed: ' + JSON.stringify(err));
    }
  }

  private async loadPhotoList(): Promise<void> {
    try {
      if (this.sessionPhotoUris.length === 0) {
        this.photoList = [];
        return;
      }
      const phAccessHelper = photoAccessHelper.getPhotoAccessHelper(getContext(this));
      const loadedAssets: photoAccessHelper.PhotoAsset[] = [];
      for (const uri of this.sessionPhotoUris) {
        try {
          const predicates = new dataSharePredicates.DataSharePredicates();
          predicates.equalTo(photoAccessHelper.PhotoKeys.URI, uri);
          const fetchOptions: photoAccessHelper.FetchOptions = {
            fetchColumns: [photoAccessHelper.PhotoKeys.URI, photoAccessHelper.PhotoKeys.DISPLAY_NAME, photoAccessHelper.PhotoKeys.DATE_ADDED],
            predicates: predicates
          };
          const fetchResult = await phAccessHelper.getAssets(fetchOptions);
          if (fetchResult.getCount() > 0) {
            const assets = await fetchResult.getAllObjects();
            if (assets.length > 0) {
              loadedAssets.push(assets[0]);
            }
          }
        } catch (err) {
          console.error('Failed to load photo for URI ' + uri + ': ' + JSON.stringify(err));
        }
      }
      loadedAssets.sort((a, b) => {
        const dateA = a.get(photoAccessHelper.PhotoKeys.DATE_ADDED) as number;
        const dateB = b.get(photoAccessHelper.PhotoKeys.DATE_ADDED) as number;
        return dateB - dateA;
      });
      this.photoList = loadedAssets;
    } catch (err) {
      console.error('Load photo list failed: ' + JSON.stringify(err));
      this.photoList = [];
    }
  }

  private async loadLatestPhotoThumbnail(): Promise<void> {
    try {
      const phAccessHelper = photoAccessHelper.getPhotoAccessHelper(getContext(this));
      const fetchOptions: photoAccessHelper.FetchOptions = {
        fetchColumns: [photoAccessHelper.PhotoKeys.URI, photoAccessHelper.PhotoKeys.DATE_ADDED],
        predicates: new dataSharePredicates.DataSharePredicates()
          .orderByDesc('date_added')
          .limit(1, 0)
      };
      const fetchResult = await phAccessHelper.getAssets(fetchOptions);
      const assets = await fetchResult.getAllObjects();
      if (assets.length > 0) {
        const latestAsset = assets[0];
        const thumbnail = await latestAsset.getThumbnail({ width: 100, height: 100 });
        this.latestPhotoThumbnail = thumbnail;
      }
    } catch (err) {
      console.error('Load thumbnail failed: ' + JSON.stringify(err));
    }
  }

  private async takePhoto(): Promise<void> {
    if (!this.photoOutput) {
      console.error('Photo output is not ready');
      return;
    }
    try {
      this.photoOutput.capture();
    } catch (err) {
      console.error('Take photo failed: ' + JSON.stringify(err));
    }
  }

  private releaseCamera(): void {
    try {
      if (this.captureSession) {
        this.captureSession.stop();
        this.captureSession.release();
        this.captureSession = null;
      }
      if (this.cameraInput) {
        this.cameraInput.close();
        this.cameraInput = null;
      }
      if (this.previewOutput) {
        this.previewOutput.release();
        this.previewOutput = null;
      }
      if (this.photoOutput) {
        this.photoOutput.release();
        this.photoOutput = null;
      }
      if (this.cameraManager) {
        this.cameraManager = null;
      }
      this.isCameraReady = false;
      this.isCameraInitialized = false;
    } catch (err) {
      console.error('Release camera failed: ' + JSON.stringify(err));
    }
  }

  private async startScan(): Promise<void> {
    try {
      this.needReinitCamera = true;
      await router.pushUrl({ url: 'pages/ScanPage' });
    } catch (err) {
      console.error('Navigate to ScanPage failed: ' + JSON.stringify(err));
    }
  }

  private async parseQRCodeAndConnect(qrContent: string): Promise<void> {
    try {
      const config: QRCodeConfig = JSON.parse(qrContent) as QRCodeConfig;
      if (config.type === 'lan' && config.ip && config.port) {
        this.serverIP = config.ip;
        this.serverPort = config.port;
        await this.connectToServer();
      } else {
        this.connectionStatus = '二维码格式错误';
      }
    } catch (err) {
      console.error('Parse QR code failed: ' + JSON.stringify(err));
      this.connectionStatus = '解析二维码失败';
    }
  }

  private async connectToServer(): Promise<void> {
    try {
      this.connectionStatus = '连接中...';
      this.tcpSocket = socket.constructTCPSocketInstance();

      this.tcpSocket.on('message', (value: socket.SocketMessageInfo) => {
        this.handleServerMessage(value.message);
      });

      this.tcpSocket.on('close', () => {
        this.isConnected = false;
        this.connectionStatus = '连接已断开';
        this.stopHeartbeat();
      });

      this.tcpSocket.on('error', (err: BusinessError) => {
        this.isConnected = false;
        this.connectionStatus = '连接错误';
        this.stopHeartbeat();
      });

      await this.tcpSocket.connect({
        address: {
          address: this.serverIP,
          port: this.serverPort,
          family: 1
        },
        timeout: 10000
      });

      this.connectionStatus = '已连接，握手中...';
      await this.doHandshake();
    } catch (err) {
      console.error('[CONNECT] ❌ Connect failed: ' + JSON.stringify(err));
      this.connectionStatus = '连接失败';
      this.isConnected = false;
    }
  }

  // ================= 修复点 1：发送文本消息 =================
  private async sendMessage(message: string): Promise<void> {
    if (!this.tcpSocket) {
      console.error('[SEND] ❌ Socket is not initialized');
      return;
    }
    try {
      // ✅ 修复：直接发送 string，鸿蒙底层会自动转为 UTF-8 字节流
      await this.tcpSocket.send({ data: message });
    } catch (err) {
      console.error('[SEND] ❌ Send failed: ' + JSON.stringify(err));
    }
  }

  // ================= 修复点 2：处理服务端消息 =================
  private handleServerMessage(data: ArrayBuffer): void {
    const decoder = new util.TextDecoder('utf-8');
    // ✅ 修复：将 ArrayBuffer 转换为 Uint8Array 供 decode 使用
    const message = decoder.decode(new Uint8Array(data));

    if (message.includes('SWEC_ACK')) {
      this.sendMessage('SWEC_READY\r\n');
    } else if (message.includes('SWEC_PCDEVICE')) {
      const jsonMatch = message.match(/SWEC_PCDEVICE (\{.*\})/);
      if (jsonMatch) {
        this.pcDeviceInfo = jsonMatch[1];
        this.isConnected = true;
        this.connectionStatus = '已连接';
        this.startHeartbeat();
      }
    } else if (message.includes('PHOTO_OK')) {
      console.info('[RECEIVE] Photo transfer success');
    } else if (message.includes('PHOTO_ERROR')) {
      console.error('[RECEIVE] Photo transfer failed');
    }
  }

  private async doHandshake(): Promise<void> {
    await this.sendMessage('SWEC_HELLO\r\n');

    setTimeout(async () => {
      const deviceData: DeviceData = {
        manufacturer: deviceInfo.manufacture || 'Unknown',
        model: deviceInfo.productModel || 'Unknown'
      };
      await this.sendMessage(`SWEC_DEVICE ${JSON.stringify(deviceData)}\r\n`);
    }, 500);
  }

  private startHeartbeat(): void {
    this.stopHeartbeat();
    this.heartbeatTimer = setInterval(() => {
      if (this.isConnected) {
        this.sendMessage('SWEC_PING\r\n');
      }
    }, 15000);
  }

  private stopHeartbeat(): void {
    if (this.heartbeatTimer !== -1) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
  }

  // ================= 修复点 3：发送照片 =================
  private async sendPhoto(photoData: ArrayBuffer): Promise<void> {
    if (!this.isConnected || !this.tcpSocket) {
      console.error('Not connected');
      return;
    }
    try {
      await this.sendMessage('PHOTO_BIN\r\n');

      const dataLength = photoData.byteLength;
      const lengthBuffer = new ArrayBuffer(4);
      const lengthView = new DataView(lengthBuffer);
      lengthView.setUint32(0, dataLength, false);

      // ✅ 修复：直接传入 ArrayBuffer
      await this.tcpSocket.send({ data: lengthBuffer });
      await this.tcpSocket.send({ data: photoData });

      console.info(`Photo sent: ${dataLength} bytes`);
    } catch (err) {
      console.error('Send photo failed: ' + JSON.stringify(err));
    }
  }

  private async disconnect(): Promise<void> {
    this.stopHeartbeat();
    if (this.tcpSocket) {
      try {
        await this.tcpSocket.close();
      } catch (err) {
        console.error('Close socket failed: ' + JSON.stringify(err));
      }
      this.tcpSocket = null;
    }
    this.isConnected = false;
    this.connectionStatus = '未连接';
  }

  build() {
    Stack() {
      if (this.hasPermission) {
        XComponent({
          id: 'cameraPreview',
          type: XComponentType.SURFACE,
          controller: this.xComponentController
        })
          .onLoad(() => {
            this.surfaceId = this.xComponentController.getXComponentSurfaceId();
            if (this.windowWidth === 0 || this.windowHeight === 0) {
              this.windowWidth = 1080;
              this.windowHeight = 1920;
            }
            this.initCamera(this.surfaceId);
          })
          .onAreaChange((oldValue: Area, newValue: Area) => {
            this.windowWidth = Number(newValue.width);
            this.windowHeight = Number(newValue.height);
          })
          .width('100%')
          .height('100%')
      } else {
        Column() {
          Text('需要摄像头权限才能使用此功能')
            .fontColor(Color.White)
            .fontSize(16)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(Color.Black)
      }

      Column() {
        Blank()
        Row() {
          Column().width(50).height(50)
          Button() {
            Circle().width(68).height(68).fill(Color.White)
          }
          .width(80).height(80)
          .backgroundColor(Color.Transparent)
          .borderWidth(4).borderColor(Color.White).borderRadius(40)
          .onClick(() => { this.takePhoto(); })

          Button() {
            if (this.latestPhotoThumbnail) {
              Image(this.latestPhotoThumbnail)
                .width(44).height(44).borderRadius(22).objectFit(ImageFit.Cover)
            } else {
              Circle().width(44).height(44).fill(Color.Black)
            }
          }
          .width(50).height(50)
          .backgroundColor('#404040')
          .borderWidth(2).borderColor(Color.White).borderRadius(25)
          .onClick(async () => {
            this.isPhotoPanelVisible = !this.isPhotoPanelVisible;
            if (this.isPhotoPanelVisible) {
              await this.loadPhotoList();
            }
          })
        }
        .width('100%').height(120)
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Center)
        .padding({ left: 20, right: 20 })
        .backgroundColor('#80000000')
      }
      .width('100%').height('100%')

      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.link'))
          .fontSize(22).fontColor([Color.White])
      }
      .width(44).height(44)
      .backgroundColor(this.isConnected ? '#4CAF50' : '#404040')
      .position({ x: '100%', y: 0 })
      .translate({ x: -54, y: 10 })
      .onClick(() => {
        if (this.isConnected) {
          this.disconnect();
        } else {
          this.startScan();
        }
      })

      if (this.isPhotoPanelVisible) {
        Row() {
          Column()
            .width('30%').height('100%')
            .onClick(() => { this.isPhotoPanelVisible = false; })

          Stack() {
            Column() {
              if (this.photoList.length > 0) {
                Grid() {
                  ForEach(this.photoList, (photoAsset: photoAccessHelper.PhotoAsset) => {
                    GridItem() {
                      Image(photoAsset.uri)
                        .width('100%').height('100%')
                        .objectFit(ImageFit.Cover).borderRadius(12)
                    }
                    .width('100%').height(150)
                    .onClick(async () => {
                      try {
                        const context = getContext(this) as common.UIAbilityContext;
                        const want: Want = {
                          action: 'ohos.want.action.viewData',
                          uri: photoAsset.uri,
                          type: 'image/*'
                        };
                        context.startAbility(want);
                      } catch (err) {
                        console.error('Open image failed: ' + JSON.stringify(err));
                      }
                    })
                  }, (photoAsset: photoAccessHelper.PhotoAsset) => photoAsset.uri)
                }
                .columnsTemplate('1fr 1fr')
                .rowsGap(2).columnsGap(5)
                .width('100%').height('100%').padding(5)
              } else {
                Text('暂无照片')
                  .fontColor('#808080').fontSize(16)
                  .width('100%').height('100%')
                  .textAlign(TextAlign.Center)
              }
            }
            .width('100%').height('100%')

            Button({ type: ButtonType.Circle }) {
              Text('×').fontColor(Color.White).fontSize(24)
            }
            .width(50).height(50)
            .backgroundColor('#404040')
            .shadow({ radius: 10, color: '#80000000', offsetX: 2, offsetY: 2 })
            .position({ x: '100%', y: '100%' })
            .translate({ x: -70, y: -70 })
            .onClick(() => { this.isPhotoPanelVisible = false; })
          }
          .width('70%').height('100%')
          .backgroundColor('#1a1a1a')
        }
        .width('100%').height('100%')
        .backgroundColor('#40000000')
      }
    }
    .width('100%').height('100%')
  }
}