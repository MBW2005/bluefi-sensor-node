# BlueFi IMU 姿态节点（中断 + 自定义串口协议 + CRC16）

一个完整的**设备端 ↔ 上位机**数据链路样板：板子用中断统计按键、读板载六轴 IMU，按自定义二进制帧格式（帧头 + 长度 + 数据 + CRC16）以 **10Hz** 通过串口上报，电脑端逐帧解析、校验并还原成物理量（m/s²、°/s）。

做的不是"点灯练习"，是**机器人传感器节点 / 电机驱动器 / ROS2 串口桥的缩小版架构**。

---

## 1. 硬件与环境

| 项 | 值 |
|---|---|
| 开发板 | HiiBot BlueFi（nRF52840，64MHz Cortex-M4F，1MB Flash / 256KB RAM，板载六轴 IMU、温湿度、麦克风、1.3" LCD） |
| 开发环境 | Arduino IDE 2.x + **Adafruit nRF52 core 0.20.5** |
| 板型选项 | BlueFi，SoftDevice 选 `0.3.2 s140 6.1.1` |
| 上位机 | Windows PowerShell（零依赖，不需要 pyserial） |

> ⚠️ **核心版本必须是 0.20.5**。用 1.7.0 时程序能跑（白灯会闪）但 USB CDC 不初始化，电脑完全看不到设备——因为这块板的板级定义是按 0.20.5 写的。

---

## 2. 协议格式（19 字节帧，payload 14 字节）

```
偏移  0    1    2    3-4     5-6   7-8   9-10   11-12  13-14  15-16  17   18
     AA   55  0E   按键    ax    ay    az     gx     gy     gz    CRC_L CRC_H
     └帧头┘   长度  └────────── payload (14B, 小端序 int16) ──────┘  └CRC16┘
```

- **帧头 `AA 55`**：接收端靠它找到"一条消息从哪开始"
- **长度 `0E`(=14)**：告诉接收端数据有多长，决定帧结束位置
- **payload**（全部 int16，**小端序**）：
  | 字段 | 字节 | 单位 | 换算 |
  |---|---|---|---|
  | 按键次数 | 2 | 次 | 无符号 |
  | ax, ay, az | 6 | **mg**（千分之一 g） | ÷1000 → m/s² |
  | gx, gy, gz | 6 | **0.1 °/s** | ÷10 → °/s |
- **CRC16-Modbus**：多项式 `0xA001`、初值 `0xFFFF`，覆盖范围 **从 LEN 到 payload 末尾**
- 上报频率：**10Hz**（100ms）

示例：`AA 55 0E 00 00 A2 FF 34 00 06 FC ...` → 按键 0、ax≈-0.094 m/s²、az≈-9.55 m/s²

---

## 3. 目录结构

```
project/
├── README.md
├── firmware/
│   ├── SensorNode/
│   │   └── SensorNode.ino      # v1：按键中断 + 4 字节 payload（9 字节帧）
│   └── ImuNode/
│       └── ImuNode.ino         # v2：+ 板载六轴 IMU，14 字节 payload（19 字节帧，10Hz）★当前版本
└── host/
    └── parse_frames.ps1        # 上位机解析器（PowerShell，同时支持 v1/v2 payload）
```

> v1 → v2 的演进正好展示了**协议里加"长度"字段的价值**：payload 从 4 字节扩到 14 字节，帧长从 9 变成 19，解析器不用改结构，读 LEN 就知道后面有多少数据。

---

## 4. 编译与烧录

1. Arduino IDE 打开 `firmware/SensorNode/SensorNode.ino`
2. 工具 → 开发板 → **BlueFi**；SoftDevice → **0.3.2 s140 6.1.1**；端口选板子的 COM 口
3. 点「上传」
4. 若上传失败（本机曾出现），走 UF2 备用通道：
   ```
   Sketch → 导出已编译的二进制 → 找到 .hex
   python uf2conv.py <hex> -c -o out.uf2 -f 0xADA52840
   双击板子 Reset → 出现 BLUEFIBOOT 盘 → 把 out.uf2 拖进去
   ```

---

## 5. 运行

```powershell
# 先关掉 Arduino 的串口监视器（同一时间只能一个程序占用端口）
powershell -ExecutionPolicy Bypass -File host\parse_frames.ps1 -Port COM3 -Seconds 10
```

运行期间按板子上的 **A 键**，观察输出：

```
帧#15 按键=0    运行=246s  CRC=OK (6092)
帧#16 按键=2    运行=246s  CRC=OK (D893)
解析完成：成功 16 帧，失败 0 帧
```

---

## 6. 关键实现点

**① 中断（不是轮询）**
```c++
volatile unsigned int press_count = 0;
void onButtonA() { press_count++; }
attachInterrupt(digitalPinToInterrupt(PIN_BUTTON1), onButtonA, RISING);
```
`volatile` 必须加：中断里改的变量，编译器会以为"没人改"而优化掉。ISR 内只做计数，绝不放 `delay` / `Serial.print`。

**② 中断与主循环解耦**
主循环用 `millis()` 做非阻塞定时，每 500ms 组一帧上报；灯的心跳和上报互不影响。**全程没有 `delay()` 阻塞主循环。**

**③ 组帧与 CRC**
CRC 覆盖 `LEN + payload`，保证"长度字段本身被校验"，接收端即使同步错位也能发现。

**④ 上位机解析（状态机思路）**
扫描字节流 → 命中 `AA 55` → 读 LEN → 取 payload → 算 CRC 比对 → 校验通过才输出。校验失败不丢弃重试，而是**跳到下一字节重新找帧头**（真实的流式解析都这么做）。

**⑤ 双通道输出**
`Serial.print` 打十六进制文本给人看，`Serial.write` 发原始字节给程序解析——**协议是二进制，不是打印出来的文字**。

---

## 7. 踩过的坑（面试可讲）

| 问题 | 现象 | 根因与解决 |
|---|---|---|
| 改代码没反应 | 按 A 键灯不动 | `code.py` 放在了 `/lib/` 里，**板子只执行根目录的 `/code.py`** |
| 程序一存就死 | 灯完全不闪 | 文件带 **UTF-8 BOM**，Python 解析器报 `SyntaxError` 第 1 行（编辑器保存问题） |
| 按键读不到 | 显示永远是未按下 | 这块板的按钮是 **上拉+按下为高**（`Pull.DOWN`），照抄 micro:bit 的"低电平有效"就会错 |
| C 程序能跑但电脑看不到板子 | 灯在闪、无 COM 口、无未知设备 | Arduino 核心 **1.7.0 与板级定义不匹配**，TinyUSB 没起来；降到 **0.20.5** 后 COM 口恢复 |
| CRC 全帧校验失败 | 上位机 14 帧全红，板子数据看着正常 | **上位机的 bug**：PowerShell 里 `[byte] -shl 8` 会截断成 0，必须 `[int]$b -shl 8` |
| 端口号突然打不开 | 上一分钟还是 COM3，重新上传后变 COM4 | 板子每次重启会重新枚举 USB，**端口号跟着变**；脚本要能传 `-Port` 参数 |

> 排查原则：**先分清"设备端错"还是"主机端错"** —— 两端各自打印自己算出的 CRC，一比对就知道谁错。

---

## 8. 面试可以怎么讲（1 分钟版）

> 用 nRF52840 做了一个传感器节点：按键用外部中断 + `volatile` 计数，主循环用 `millis()` 非阻塞定时，每 500ms 组一个 9 字节帧（帧头 0xAA55 + 长度 + 4 字节数据 + CRC16-Modbus）从串口发出；电脑端写了解析器，做帧同步、CRC 校验和字段还原，实测连续 16 帧零误码。调试中遇到过板级支持包版本不匹配导致 USB CDC 不枚举、以及上位机字节移位截断造成的 CRC 误判，都是通过两端各自打印校验值定位的。

**可能被追问**：为什么用中断不用轮询？为什么加 volatile？CRC 覆盖范围为什么包含长度字段？小端序是什么？丢字节了怎么重新同步？

---

## 9. 下一步

- 上位机换成 Python，画实时曲线（后面调 PID 要用）
- 加**应答机制**：主机下发命令帧（改采样率/校准），设备回 ACK
- 用加速度算倾角 `atan2(ay, az)`，做**水平仪**；再加互补滤波融合陀螺仪
