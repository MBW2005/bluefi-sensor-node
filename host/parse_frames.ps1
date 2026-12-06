# BlueFi 串口协议上位机（解析 AA55 帧 + CRC16 校验）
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
    } else { Start-Sleep -Milliseconds 20 }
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
            $count = 0; $secs = 0
            if ($len -ge 2) { $count = [int]$data[$i + 3] -bor ([int]$data[$i + 4] -shl 8) }
            if ($len -ge 4) { $secs  = [int]$data[$i + 5] -bor ([int]$data[$i + 6] -shl 8) }
            $ok++
            Write-Host ("帧#{0,-2} 按键={1,-4} 运行={2}s  CRC=OK ({3:X4})" -f $ok, $count, $secs, $crcRx) -ForegroundColor Green
        } else {
            $bad++
            Write-Host ("CRC 校验失败: 收到 {0:X4} / 计算 {1:X4}" -f $crcRx, $crcCalc) -ForegroundColor Red
        }
        $i = $finish
    } else {
        $i++
    }
}

Write-Host "`n解析完成：成功 $ok 帧，失败 $bad 帧" -ForegroundColor Cyan