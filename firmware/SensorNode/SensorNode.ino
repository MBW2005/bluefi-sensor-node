// BlueFi 传感器节点固件
// 功能：按键中断计数 + 自定义串口协议（帧头 0xAA55 + 长度 + 数据 + CRC16）
// 平台：HiiBot BlueFi (nRF52840) + Adafruit nRF52 Arduino core 0.20.5
// 说明：Serial.print 打印十六进制给人看，Serial.write 发送真正的二进制帧给上位机

volatile unsigned int press_count = 0;

void onButtonA() {
  press_count++;
}

// CRC16-Modbus（多项式 0xA001，初值 0xFFFF）
uint16_t crc16(const uint8_t *data, uint8_t len) {
  uint16_t crc = 0xFFFF;
  for (uint8_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (uint8_t j = 0; j < 8; j++) {
      if (crc & 0x0001) crc = (crc >> 1) ^ 0xA001;
      else              crc >>= 1;
    }
  }
  return crc;
}

// 组帧：[0xAA][0x55][LEN][payload...][CRC_lo][CRC_hi]
// CRC 覆盖范围：从 LEN 字节到 payload 末尾
uint8_t buildFrame(uint8_t *buf, const uint8_t *payload, uint8_t len) {
  uint8_t n = 0;
  buf[n++] = 0xAA;
  buf[n++] = 0x55;
  buf[n++] = len;
  for (uint8_t i = 0; i < len; i++) buf[n++] = payload[i];
  uint16_t crc = crc16(buf + 2, n - 2);
  buf[n++] = crc & 0xFF;
  buf[n++] = crc >> 8;
  return n;
}

void setup() {
  Serial.begin(115200);
  pinMode(PIN_BUTTON1, INPUT_PULLDOWN);
  pinMode(LED_WHITE, OUTPUT);
  attachInterrupt(digitalPinToInterrupt(PIN_BUTTON1), onButtonA, RISING);
  delay(1500);
  Serial.println("=== BlueFi sensor node ===");
}

void loop() {
  static uint32_t last = 0;

  // 每 500ms 上报一帧（不用 delay，主循环不会卡死）
  if (millis() - last >= 500) {
    last = millis();

    uint8_t payload[4];
    uint16_t c = press_count;
    payload[0] = c & 0xFF;          // 按键数 低字节
    payload[1] = c >> 8;            // 按键数 高字节（小端序）
    uint16_t s = millis() / 1000;
    payload[2] = s & 0xFF;          // 运行秒数 低字节
    payload[3] = s >> 8;            // 运行秒数 高字节

    uint8_t buf[16];
    uint8_t n = buildFrame(buf, payload, 4);

    // 人可读的十六进制（调试用）
    Serial.print("TX:");
    for (uint8_t i = 0; i < n; i++) {
      Serial.print(' ');
      if (buf[i] < 16) Serial.print('0');
      Serial.print(buf[i], HEX);
    }
    Serial.println();

    // 真正的协议字节（给上位机）
    Serial.write(buf, n);
  }

  // 心跳灯：500ms 翻转
  digitalWrite(LED_WHITE, ((millis() / 500) % 2) ? HIGH : LOW);
}
