# 明唐BMS iOS 版（SwiftUI + CoreBluetooth）

这是根据安卓版 `明唐BMS 1.3.0` 逆向 BLE 协议后重写的 iOS 工程源码。

> ⚠️ **重要前提**：当前交付的是**源码工程**，不是编译好的安装包。
> 因为本环境是 Linux 沙箱，没有 Xcode / Swift 编译器，无法生成 iOS 可执行文件。
> iOS 应用只能在 macOS 上编译——但**你不需要买 Mac**，见下方方案。

---

## 🟢 没有 Mac？三种免费/低成本方案（按推荐排序）

### 方案 A：GitHub Actions 免费云端编译（推荐，完全免费）
GitHub 提供每月免费的 macOS 构建时长，个人项目足够用。

1. 注册一个 [GitHub](https://github.com) 账号
2. 点右上角 `+` → `New repository`，仓库名随便（如 `bms-ios`），选 **Public**（私有仓库免费额度少），勾选 "Add a README file"，创建
3. 把本文件夹里**所有内容**（包括隐藏的 `.github` 文件夹）上传到这个仓库：
   - 网页上传：点 `Add file` → `Upload files`，全选拖入。⚠️ 网页上传不带隐藏文件夹，需另外手动建 `.github/workflows/build.yml`
   - 或用 Git 命令（推荐，能带上隐藏文件）：
     ```bash
     cd MingTangBMS_iOS
     git init
     git add -A
     git commit -m "init"
     git remote add origin https://github.com/你的用户名/bms-ios.git
     git branch -M main
     git push -u origin main
     ```
4. 推送后进入仓库的 **Actions** 标签页，等几分钟，工作流会自动编译
5. 编译完成后，点进那次运行，页面底部 **Artifacts** 里有 `MingTangBMS-ipa`，下载解压得到 `.ipa`
6. 把 `.ipa` 改名为 `.tipa`，传到 iPhone，用 TrollStore 打开安装

> 若 Actions 没自动跑，进入 Actions 页面点 `Run workflow` 手动触发一次即可。

### 方案 B：租按小时计费的云 Mac（最快，约 ¥7/小时）
适合不想折腾 GitHub 的情况。

1. 注册 [MacinCloud](https://www.macincloud.com/) → 买 **Pay-As-You-Go**（按小时，约 $1/小时，新用户有 1 天免费试用）
2. 按邮件指引用浏览器/RDP 连上云 Mac
3. 把本文件夹传上去（网盘/Dropbox 中转）
4. 打开「终端」，执行：
   ```bash
   cd MingTangBMS_iOS
   bash build.sh
   ```
5. 脚本会自动生成 `MingTangBMS.tipa`，下载传回 iPhone 用 TrollStore 安装

> 编译一次通常 1-3 分钟，按小时计费也就几块钱。用完记得退出，避免持续扣费。

### 方案 C：找有 Mac 的朋友
把整个文件夹发给朋友，让他执行 `bash build.sh`（会自动装好所需工具），把生成的 `.tipa` 发回给你即可。

---

## 已完成

- ✅ BLE 协议逆向（UUID、服务发现、读写、通知、HEX 分帧）—— 见 `PROTOCOL.md`
- ✅ `BLEManager.swift`：CoreBluetooth 完整实现（扫描/连接/发现服务/读写/通知/帧处理）
- ✅ SwiftUI 界面：设备扫描页、连接状态、数据仪表盘、原始报文、指令发送
- ✅ `Info.plist`：蓝牙权限配置

## 待完成（需真机数据 / 后续迭代）

- ⏳ 数据字段解析（SOC/电压/温度/电流等）—— **需要你提供一帧真机报文**
- ⏳ 各 BMS 参数配置页面（安卓有 254 个 Fragment）
- ⏳ 固件升级、扫码、网络/ JT808 通道

---

## 一、用 Xcode 编译

### 1. 新建工程
1. 打开 Xcode → `File` → `New` → `Project`
2. 选择 **iOS → App**
3. 填写：
   - Product Name: `MingTangBMS`
   - Team: 选 **None**（走巨魔侧载不需要签名）
   - Identifier: 随意，如 `com.yourname.mingtangbms`
   - Interface: **SwiftUI**
   - Language: **Swift**
   - Deployment Target: **iOS 15.0**（适配你的 15.2.1）

### 2. 导入源码
把本目录 `Sources/` 下的 4 个文件拖进 Xcode 工程（勾选 "Copy items if needed"）：
- `MingTangBMSApp.swift`
- `BLEManager.swift`
- `ContentView.swift`
- `Info.plist`

> 新建工程默认会带一个 `App 名App.swift` 和 `ContentView.swift`，**删除默认的那两个**，再用上面的替换。
> `Info.plist` 如工程已用生成式配置，可直接把里面 `NSBluetoothAlwaysUsageDescription` 等蓝牙权限键加到工程的 Info 设置里。

### 3. 设置签名
- 选中 Target → Signing & Capabilities
- 勾选 **Remove from Team** / Team 选 None
- 若要求签名，选择 **Signing Certificate: None**（因为要用巨魔重签）

### 4. 编译出包
1. 顶部设备选 **Any iOS Device (arm64)**（⚠️ 不要选模拟器，模拟器蓝牙能力有限）
2.菜单 `Product` → **Archive**
3. Archive 完成后 → `Distribute App` → 选 **Copy App** 或直接选 Debug 模式导出
4. 也可以用命令行（需装得 fir / 或用 Xcode 图形界面导出 .ipa）
5. 更简单的方式：`Product` → `Build`（⌘B），然后在 DerivedData 里找到 `.app`，压缩成 zip 改名为 `.tipa`

### 5. 生成 .tipa
巨魔接受的 `.tipa` 本质就是 zip 包：
```bash
cd ~/Library/Developer/Xcode/DerivedData/MingTangBMS-xxx/Build/Products/Debug-iphoneos/
zip -q -r MingTangBMS.tipa MingTangBMS.app
```

---

## 二、巨魔侧载安装

1. 把生成的 `MingTangBMS.tipa` 传到 iPhone（AirDrop / 文件 App / 网页）
2. 在「文件」App 里长按该文件 → 共享 → **用 TrollStore 打开**
3. TrollStore 会提示安装 → 确认
4. 桌面出现「明唐BMS」图标，打开即可

> 若无 Mac：可用爱思助手、Sideloadly 等工具对 `.ipa` 用个人证书签名后安装（7天有效），
> 或请把 `.app` 发给有 Mac 的朋友帮忙打包成 `.tipa`。

---

## 三、校准数据字段（关键下一步）

编译运行、连接上你的 BMS 设备后：

1. 在 App 的「原始报文」区域会显示设备发来的 HEX 帧
2. 复制一段**完整帧**（以 `5B454E445D` 结尾）
3. 把这段帧发给我，我会：
   - 解析出各字段字节偏移
   - 补充 SOC / 电压 / 温度 / 电流 / 继电器状态等到仪表盘

有真机数据后，这个 App 才能从"框架可用"变成"完整可用"。

---

## 技术说明

- 最低系统：iOS 15.0（适配你的 iPhone XS 15.2.1）
- 蓝牙：CoreBluetooth，走 BLE GATT（设备需为 BLE 模式；若为纯 SPP 经典蓝牙则 iOS 无法连接）
- 协议细节与逆向证据：见 `PROTOCOL.md`
