# BlueFi IMU 节点上位机：解析 AA55 帧 + CRC16，还原按键数与 IMU 姿态数据
# 用法： powershell -ExecutionPolicy Bypass -File parse_frames.ps1 [-Port COM3] [-Seconds 10]

param(
    [string]$Port = 'COM3',
    [int]$Seconds = 10
)

function Get-Crc16 {
    param([byte[]]$Data)
    $crc = 0xFFFF
    foreach ($b in $Data) {
        $crc = $crc -bxor $b
        for ($j = 0; $j -lt 8; $j++) {
            if ($crc -band 1) { $crc = ($crc -shr 1) -bxor 0xA001 }
            else { $crc = $crc -shr 1 }
        }
        $crc = $crc -band 0xFFFF
    }
    return $crc
}

function Get-S16 {
    param([byte[]]$D, [int]$Off)
    $v = [int]$D[$Off] -bor ([int]$D[$Off + 1] -shl 8)
    if ($v -gt 32767) { $v = $v - 65536 }
    return $v
}

$sp = New-Object System.IO.Ports.SerialPort($Port, 115200, 'None', 8, 'One')
$sp.DtrEnable = $true
$sp.RtsEnable = $true
try { $sp.Open() } catch { Write-Host "打不开 $Port : $($_.Exception.Message)"; exit 1 }

Write-Host "监听 $Port，$Seconds 秒..." -ForegroundColor Cyan
$list = New-Object 'System.Collections.Generic.List[byte]'
$deadline = (Get-Date).AddSeconds($Seconds)
while ((Get-Date) -lt $deadline) {
    if ($sp.BytesToRead -gt 0) {
        $tmp = New-Object byte[] $sp.BytesToRead
        $n = $sp.Read($tmp, 0, $tmp.Length)
        for ($i = 0; $i -lt $n; $i++) { $list.Add($tmp[$i]) }
    } else { Start-Sleep -Milliseconds 10 }
}
$sp.Close()

$data = $list.ToArray()
Write-Host "收到 $($data.Length) 字节，开始解析`n" -ForegroundColor Cyan

$i = 0; $ok = 0; $bad = 0
while ($i -lt $data.Length - 2) {
    if ($data[$i] -eq 0xAA -and $data[$i + 1] -eq 0x55) {
        if ($i + 2 -ge $data.Length) { break }
        $len = $data[$i + 2]
        $finish = $i + 3 + $len + 2
        if ($finish -gt $data.Length) { break }

        $crcRx = [int]$data[$finish - 2] -bor ([int]$data[$finish - 1] -shl 8)
        $crcArea = New-Object byte[] ($finish - 2 - ($i + 2))
        [Array]::Copy($data, $i + 2, $crcArea, 0, $crcArea.Length)
        $crcCalc = Get-Crc16 -Data $crcArea

        if ($crcRx -eq $crcCalc) {
            $payload = New-Object byte[] $len
            [Array]::Copy($data, $i + 3, $payload, 0, $len)
            $ok++
            if ($len -ge 14) {
                $press = [int]$payload[0] -bor ([int]$payload[1] -shl 8)
                $ax = Get-S16 $payload 2;  $ay = Get-S16 $payload 4;  $az = Get-S16 $payload 6
                $gx = Get-S16 $payload 8;  $gy = Get-S16 $payload 10; $gz = Get-S16 $payload 12
                Write-Host ("帧#{0,-3} 按键={1,-3} a=({2,6:N2},{3,6:N2},{4,6:N2}) m/s2   g=({5,6:N1},{6,6:N1},{7,6:N1}) dps" -f `
                    $ok, $press, ($ax/1000), ($ay/1000), ($az/1000), ($gx/10), ($gy/10), ($gz/10)) -ForegroundColor Green
            } else {
                $press = 0
                if ($len -ge 2) { $press = [int]$payload[0] -bor ([int]$payload[1] -shl 8) }
                Write-Host ("帧#{0,-3} 按键={1,-3} LEN={2}  CRC=OK" -f $ok, $press, $len) -ForegroundColor Green
            }
        } else {
            $bad++
            Write-Host ("CRC 失败: 收到 {0:X4} / 计算 {1:X4}" -f $crcRx, $crcCalc) -ForegroundColor Red
        }
        $i = $finish
    } else {
        $i++
    }
}

Write-Host "`n解析完成：成功 $ok 帧，失败 $bad 帧" -ForegroundColor Cyan