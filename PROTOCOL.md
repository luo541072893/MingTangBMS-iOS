# 明唐BMS BLE 通信协议（逆向文档）

> ⚠️ **重要勘误（2026-12-04）**：下文是基于 APK 静态分析的早期推断，其中 「E1=设备信息 / E2=实时数据」「主服务 fa00」等判断**已被真机实证推翻**。
> 请以 [`PROTOCOL_B321_实证完整版.md`](PROTOCOL_B321_实证完整版.md) 为准（厂家 App 反编译 + nRF/HCI 抓包实证）：
> - **设备不主动推数据**：连上后必须写 ASCII 命令 `stateread`，设备才回 E1 帧；6 秒周期重写刷新。
> - **E1(stateread)=实时数据**（电压/电流/SOC/温度/各串电压），**E2(settingread)=保护阈值参数**（早期搞反了）。
> - 数据走 Notification(0x1B)，帧尾 `[END]`；TLV 为 `[00][Tag][Len][Value]` 大端，每字段前有 `0x00` 前导。
> - 换算：总电压/100→V，电流/1000→A，温度/100→℃，容量/1000→Ah，SOC 直接为 %。
> - 数据特征按属性动态识别（HCI 实测 handle 0x000E，UUID 随设备变，不要写死）。
> **二次勘误（2026-12-05，真机反馈）**：
> - **电流 tag 对调**：APK 源码 `case 13(0x0D)→chCur(充电)`、`case 15(0x0F)→dChCur(放电)`，均为 signed be32。此前按早期文档写成 0x0D=放电/0x0F=充电，导致充放电相反——已对调。
> - **GPS 状态 tag 0x36**：APK `case 54 → gpsFixed/gpsCount/epoState`，实证 `00 01 01`=已定位/1星/EPO已下载。板子 BLE **不返回速度值**；原厂 App 的「GPS 车速」来自手机定位 `AMapLocation.getSpeed()`，iOS 端用 CoreLocation (`GPSSpeedManager.swift`) 实现。
> - **铁塔 8902 帧换算**：电压/电流统一 ×0.01（此前误用 ×0.1 导致小数点错一位）。8902 帧电流负值=充电、正值=放电。
> - **铁塔电芯串段**：按特征 UUID 末位定串段（8903→1~10串 / 8904→11~20串 / 8907→21~30串），此前用轮询数组索引导致 20 串被识别成 30 串。
> 当前 `BLEManager.swift` / `TowerBLEManager.swift` 已按上述修正。下文仅保留作 APK 静态分析存档。

> 来源：逆向 `明唐BMS 1.3.0 免登录版.apk`，包名 `com.example.mingtangbms`
> 逆向方式：解包 APK → dex 静态分析（androguard）→ 交叉引用定位 BLE 代码
> 核心类：`com.example.mingtangbms.fragment.FragmentBt`、`bt/BluetoothChatService`

---

## 1. 连接方式：双模（SPP + BLE）

该 App 同时实现了两套蓝牙通信：

| 通道 | 实现类 | iOS 可用性 |
|---|---|---|
| 经典蓝牙 SPP | `BluetoothChatService`（`createRfcommSocketToServiceRecord`，UUID `00001101-0000-1000-8000-00805F9B34FB`） | ❌ iOS 不支持（需 MFi） |
| BLE GATT | `FragmentBt`（`bleConnect` / `initServiceAndCharacter` / `readData` / `sendMsg` / `BluetoothGattCallback`） | ✅ CoreBluetooth 支持 |

**iOS 版走 BLE 通道，可行。**

---

## 2. 设备识别

- 设备名正则（源码中的字符串）：`(B)\d{3}[A-Z]{1}\d{7}`
  - 即：`B` + 3位数字 + 1个大写字母 + 7位数字，例如 `B101N1234567`
- 型号白名单（`FragmentBt.<init>` 中的字符串常量）：
  `B101N, B104N, B105N, B108N, B109N, B121N, B128N, B201N, B202N, B203N, B205N, B301N, B302N, B303N, B312N, B321N, B501N, B506N, B507N, B508N, B516N, B518N, B526N, B528N, B529N ...`
- 扫描：Android 用 `BluetoothLeScanner` + `ScanCallback`；iOS 用 `CBCentralManager.scanForPeripherals`

---

## 3. GATT 服务与特征 UUID

逆向 `initServiceAndCharacter` 方法得到：

| 项 | UUID | 说明 |
|---|---|---|
| 主服务 | `0000fa00-0000-1000-8000-00805f9b34fb` | 设备自定义服务（源码写死判断） |
| 电池服务 | `0000180f-0000-1000-8000-00805f9b34fb` | 标准 Battery Service |
| 通知特征 | `00002a18-0000-1000-8000-00805f9b34fb` | `onServicesDiscovered` 中写死订阅 |
| SPP 服务 | `00001101-0000-1000-8000-00805f9b34FB` | 经典蓝牙串口（iOS 不用） |

**关键**：安卓版并非把所有 UUID 写死，而是**遍历所有服务下的所有特征，按特征属性（PROPERTY_READ / WRITE / NOTIFY / INDICATE）动态归类**为：
- `read_UUID_chara` / `read_UUID_service`
- `write_UUID_chara` / `write_UUID_service`
- `notify_UUID_chara` / `notify_UUID_service`
- `indicate_UUID_chara` / `indicate_UUID_service`

iOS 版 `BLEManager` 已按同样逻辑实现（发现服务后遍历特征，按 `CBCharacteristicProperties` 分类）。

---

## 4. 数据帧格式

### 接收（设备 → App）
逆向 `FragmentBt$6.onCharacteristicChanged`：

1. 收到字节 → `HexUtil.byte2HexStr()` 转为**大写 HEX 字符串**
2. 追加到累积缓冲区 `access$1600`
3. 判断缓冲区是否 `endsWith("5B454E445D")`
   - `5B454E445D` = ASCII `[END]`（帧结束标志）
4. 若命中 → 截取完整帧交给 UI 线程处理，并清空缓冲

**iOS 实现**：`BLEManager.ingest(data:)` 完全复刻此逻辑。

### 发送（App → 设备）
逆向 `sendMsg`：
1. 取 `write_UUID_service` → `write_UUID_chara`
2. 把指令字符串 `getBytes()` 转字节（部分指令是 HEX 字节数组）
3. `setValue(byte[])` → `writeCharacteristic()`

**iOS 实现**：`sendCommand(_:)` 文本、`sendHexCommand(_:)` 字节数组。

---

## 5. 已知指令 / 数据线索

| 线索 | 值 | 来源 |
|---|---|---|
| 帧结束标志 | `5B454E445D` (`[END]`) | `onCharacteristicChanged` |
| 登录/用户信息键 | `MTBMSUserInfo`、`login_time` | `FragmentBt.onViewClick` |
| 指令下发（网络通道） | `BtComandBean` → JSON：`number` / `username` / `cmds` / `sendtime` | `BtComandBean.toJsonString` |
| 功能参数 | 充电/放电过流保护（L1/L2/L3）、加热温度（启动/停止/恢复/禁止）、继电器状态、预热、均衡、SOC、电流、电压、温度、ICCID/IMEI/IP/定位 | 大量 Fragment 的 ViewBinding ID |

---

## 6. 字段待校准（重要）

App 从 HEX 帧中解析出 SOC / 电压 / 温度 / 电流 / 继电器状态等具体字段，这部分逻辑分散在 254 个 Fragment 类中，**字节偏移依赖具体设备型号与固件**。

仅凭静态逆向无法 100% 确定每个字段的字节位置，需要**真机抓一帧真实数据**来校准：

> 请在 App 的「原始报文」区域复制一段完整帧（以 `5B454E445D` 结尾）发给我，
> 我即可完成字段解析映射，把仪表盘补充成完整的 SOC/电压/温度展示。

---

## 7. 项目规模说明

- 应用自有类：**425 个**，其中 `fragment` 包 **254 个**（各类 BMS 参数配置页）
- 其他模块：`zxingnew`(扫码21) / `utils`(20) / `filePicker`(15) / `okhttp`(15) / `adapter`(14) / `bean`(14) / `jt808`(9，车载定位协议) / `bt`(5) / `update`(4，固件升级) / `ftp`(3) / `fastsocketclient`(6)

"完整复刻"全部 254 个参数页面属于大型工程，超出一次性交付范围。本工程交付：
- ✅ 完整的 BLE 扫描/连接/服务发现/读写/通知/分帧框架（协议正确）
- ✅ 数据驱动的仪表盘 UI 骨架
- ⏳ 具体字段解析（待真机数据校准）
- ⏳ 参数配置页 / 固件升级 / 扫码 / 网络通道（可后续按需扩展）
