// BlueFi IMU 姿态节点
// payload(14B): 按键数(2) + ax,ay,az(mg, 2B each) + gx,gy,gz(0.1dps, 2B each)
// 帧: AA 55 | LEN(=0E) | payload | CRC16-Modbus(2)
// 平台: HiiBot BlueFi (nRF52840) + Adafruit nRF52 core 0.20.5 + Adafruit LSM6DS

#include <Wire.h>
#include <Adafruit_LSM6DS33.h>

Adafruit_LSM6DS33 lsm;
bool imu_ok = false;

volatile unsigned int press_count = 0;

void onButtonA() {
  press_count++;
}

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

// 小端序写入 int16
void put16(uint8_t *p, int16_t v) {
  uint16_t u = (uint16_t)v;
  p[0] = u & 0xFF;
  p[1] = u >> 8;
}

void setup() {
  Serial.begin(115200);
  pinMode(PIN_BUTTON1, INPUT_PULLDOWN);
  pinMode(LED_WHITE, OUTPUT);
  attachInterrupt(digitalPinToInterrupt(PIN_BUTTON1), onButtonA, RISING);

  Wire1.begin();
  imu_ok = lsm.begin_I2C(0x6A, &Wire1);

  delay(1000);
  Serial.println(imu_ok ? "=== IMU node: IMU OK ===" : "=== IMU node: IMU FAILED ===");
}

void loop() {
  static uint32_t last = 0;

  // 10Hz 上报
  if (millis() - last >= 100) {
    last = millis();

    sensors_event_t a, g, t;
    if (imu_ok) lsm.getEvent(&a, &g, &t);

    int16_t ax = imu_ok ? (int16_t)(a.acceleration.x * 1000) : 0;
    int16_t ay = imu_ok ? (int16_t)(a.acceleration.y * 1000) : 0;
    int16_t az = imu_ok ? (int16_t)(a.acceleration.z * 1000) : 0;
    int16_t gx = imu_ok ? (int16_t)(g.gyro.x * 10) : 0;
    int16_t gy = imu_ok ? (int16_t)(g.gyro.y * 10) : 0;
    int16_t gz = imu_ok ? (int16_t)(g.gyro.z * 10) : 0;

    uint8_t payload[14];
    put16(payload + 0,  (int16_t)press_count);
    put16(payload + 2,  ax);
    put16(payload + 4,  ay);
    put16(payload + 6,  az);
    put16(payload + 8,  gx);
    put16(payload + 10, gy);
    put16(payload + 12, gz);

    uint8_t buf[24];
    uint8_t n = buildFrame(buf, payload, 14);
    Serial.write(buf, n);
  }

  // 心跳灯 1Hz
  digitalWrite(LED_WHITE, ((millis() / 500) % 2) ? HIGH : LOW);
}
