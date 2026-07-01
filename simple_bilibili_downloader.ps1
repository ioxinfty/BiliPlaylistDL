#Requires -Version 5.0

<#
.SYNOPSIS
    B站视频批量下载工具（Class 版本）

.DESCRIPTION
    使用 PowerShell Class 实现，避免 function 返回值的缺陷
    支持批量下载 B站视频，自动去重、创建目录结构
    支持从文件加载或直接从数组加载 BV 号列表
    在合集中使用 xpath `//div[@class='list-video-item']//a[@class='bili-cover-card']/@href` 取链接
    可以使用 正则 `(?<=video\/)(?<id>[^\/]+)` 取 id 

.EXAMPLE
    # 示例 1: 从数组加载
    $bvList = @("BV1E3Jg65EC6", "BV1iTjM6tEso")
    $downloader = [SimpleDownloader]::new()
    $downloader.LoadBvList($bvList)
    $downloader.DownloadAll()

.EXAMPLE
    # 示例 2: 从文件加载
    $downloader = [SimpleDownloader]::new("D:\Downloads")
    $downloader.LoadBvListFromFile("bv_list.txt")
    $downloader.DownloadAll()

.EXAMPLE
    # 示例 3: 直接运行脚本（使用默认列表）
    # 修改脚本末尾的 $DefaultBvList 变量来自定义默认列表
    .\simple_bilibili_downloader.ps1

.NOTES
    作者: AI Assistant
    依赖: BBDown (https://github.com/nilaoda/BBDown)
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false, HelpMessage = "输出目录")]
    [string]$OutputDir = "./downloads",
    
    [Parameter(Mandatory = $false, HelpMessage = "BV 号列表文件")]
    [string]$BvListFile
)

$ErrorActionPreference = "Stop"

# 设置当前目录为脚本所在目录
$scriptDir = $PSScriptRoot
if ($scriptDir) {
    Set-Location $scriptDir
    Write-Host "脚本目录: $scriptDir" -ForegroundColor Cyan
}

# 简单下载器类
class SimpleDownloader {
    # 属性
    [string]$OutputDir
    [array]$BvList
    [int]$TotalCount
    [int]$CompletedCount
    [int]$FailedCount
    [System.Collections.Generic.List[string]]$FailedList
    
    # 构造函数
    SimpleDownloader() {
        $this.Init()
    }
    
    SimpleDownloader([string]$outputDir) {
        $this.Init()
        $this.OutputDir = $outputDir
    }
    
    # 初始化
    hidden [void] Init() {
        $this.OutputDir = "./downloads"
        $this.BvList = @()
        $this.TotalCount = 0
        $this.CompletedCount = 0
        $this.FailedCount = 0
        $this.FailedList = [System.Collections.Generic.List[string]]::new()
    }
    
    # 获取安全的文件名
    hidden [string] GetSafeFileName([string]$name) {
        if ([string]::IsNullOrEmpty($name)) {
            return "unnamed"
        }
        
        $invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
        $safeName = $name
        
        foreach ($char in $invalidChars) {
            $safeName = $safeName.Replace($char, '_')
        }
        
        # 替换其他可能有问题的字符
        $safeName = $safeName.Replace(' ', '_')
        $safeName = $safeName.Replace(':', '_')
        $safeName = $safeName.Replace('?', '_')
        $safeName = $safeName.Replace('*', '_')
        $safeName = $safeName.Replace('|', '_')
        $safeName = $safeName.Replace('<', '_')
        $safeName = $safeName.Replace('>', '_')
        $safeName = $safeName.Replace('"', '_')
        $safeName = $safeName.Replace('/', '_')
        $safeName = $safeName.Replace('\', '_')
        
        # 限制长度
        if ($safeName.Length -gt 100) {
            $safeName = $safeName.Substring(0, 100)
        }
        
        return $safeName
    }
    
    # 标准化 BV 号/URL 输入，返回完整的标准化 URL
    hidden [string] NormalizeBvInput([string]$inputStr) {
        if ([string]::IsNullOrWhiteSpace($inputStr)) {
            return $null
        }
        
        $inputStr = $inputStr.Trim()
        
        # 如果是完整 URL（使用 [System.Uri] 解析）
        if ($inputStr -match '^https?://') {
            try {
                $uri = [System.Uri]::new($inputStr)
                
                # 去掉查询字符串，获取标准化后的完整 URL
                $normalizedUrl = $uri.GetLeftPart([System.UriPartial]::Path)
                
                # 验证是否是 B站视频 URL
                if ($normalizedUrl -match '/video/([BVbv][A-Za-z0-9]+)') {
                    return $normalizedUrl
                }
                else {
                    Write-Warning "无法从 URL 中识别 B站视频: $inputStr"
                    return $null
                }
            }
            catch {
                Write-Warning "解析 URL 失败: $inputStr, 错误: $_"
                return $null
            }
        }
        # 如果是纯 BV 号（以 BV 或 bv 开头）
        elseif ($inputStr -match '^[BVbv][A-Za-z0-9]+$') {
            # 拼接成完整 URL
            return "https://www.bilibili.com/video/$inputStr"
        }
        # 其他格式，尝试直接返回（兼容旧逻辑）
        else {
            Write-Warning "无法识别的输入格式: $inputStr，将尝试作为 BV 号处理"
            return "https://www.bilibili.com/video/$inputStr"
        }
    }
    
    # 从文件加载 BV 号列表
    [void] LoadBvListFromFile([string]$filePath) {
        Write-Host "========== 从文件加载 BV 号列表 ==========" -ForegroundColor Magenta
        
        if ([string]::IsNullOrEmpty($filePath)) {
            throw "文件路径不能为空"
        }
        
        if (-not (Test-Path -LiteralPath $filePath)) {
            throw "文件不存在: $filePath"
        }
        
        Write-Host "从文件读取 BV 号: $filePath" -ForegroundColor Cyan
        $localBvList = Get-Content -Path $filePath | Where-Object { $_.Trim() -ne "" }
        
        $this.LoadBvList($localBvList)
    }
    
    # 从列表加载 BV 号（重载方法）
    [void] LoadBvList([array]$bvList) {
        Write-Host "========== 加载 BV 号列表 ==========" -ForegroundColor Magenta
        
        if ($null -eq $bvList -or $bvList.Count -eq 0) {
            throw "BV 号列表不能为空，请提供有效的 BV 号列表"
        }
        
        # 标准化并提取 BV 号
        Write-Host "标准化输入..." -ForegroundColor Cyan
        $extractedBvList = @()
        $invalidCount = 0
        
        foreach ($item in $bvList) {
            $bvid = $this.NormalizeBvInput($item.ToString())
            if ($null -ne $bvid) {
                $extractedBvList += $bvid
            }
            else {
                $invalidCount++
                Write-Warning "跳过无效输入: $item"
            }
        }
        
        if ($invalidCount -gt 0) {
            Write-Host "⚠ 跳过 $invalidCount 个无效输入" -ForegroundColor Yellow
        }
        
        # 验证列表不为空
        if ($extractedBvList.Count -eq 0) {
            throw "BV 号列表为空或所有输入均无效，请提供有效的 BV 号列表"
        }
        
        # 去重：移除重复的 BV 号
        $originalCount = $extractedBvList.Count
        $localBvList = $extractedBvList | Select-Object -Unique
        $deduplicatedCount = $localBvList.Count
        
        if ($originalCount -ne $deduplicatedCount) {
            $removedCount = $originalCount - $deduplicatedCount
            Write-Host "✓ 已移除 $removedCount 个重复的 BV 号（原始: $originalCount，去重后: $deduplicatedCount）" -ForegroundColor Yellow
        }
        
        $this.BvList = $localBvList
        $this.TotalCount = $localBvList.Count
        
        Write-Host "✓ 共 $($this.TotalCount) 个视频待下载" -ForegroundColor Green
    }
    
    # 从 URL 中提取 BV 号
    hidden [string] ExtractBvId([string]$url) {
        if ($url -match '/video/([BVbv][A-Za-z0-9]+)') {
            return $matches[1]
        }
        else {
            # 如果无法提取 BV 号，使用哈希值
            $hash = [System.BitConverter]::ToString(
                [System.Security.Cryptography.SHA256]::Create().ComputeHash(
                    [System.Text.Encoding]::UTF8.GetBytes($url)
                )
            ).Replace("-", "").Substring(0, 16)
            return "video_$hash"
        }
    }
    
    # 创建临时下载目录
    hidden [string] GetOrCreateTempDirectory([string]$bvid) {
        $tempDir = Join-Path $this.OutputDir "temp_$bvid"
        if (-not (Test-Path -LiteralPath $tempDir)) {
            New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
            Write-Host "✓ 创建临时目录: $tempDir" -ForegroundColor Green
        }
        return $tempDir
    }
    
    # 执行 BBDown 下载
    hidden [bool] InvokeBBDownDownload([string]$url, [string]$tempDir) {
        Write-Host "开始下载..." -ForegroundColor Yellow
        Write-Host "执行命令: BBDown $url" -ForegroundColor Gray
        
        # 保存当前目录
        $originalPath = $PWD.Path
        
        try {
            # 切换到临时目录
            Set-Location $tempDir
            
            # 执行 BBDown
            & BBDown $url 2>&1 | ForEach-Object {
                Write-Host $_
            }
            
            # 检查执行结果
            if ($LASTEXITCODE -ne 0) {
                Write-Error "BBDown 执行失败，错误码: $LASTEXITCODE"
                return $false
            }
            
            Write-Host "✓ 下载完成" -ForegroundColor Green
            return $true
        }
        catch {
            Write-Error "下载失败: $_"
            return $false
        }
        finally {
            # 恢复原始目录
            if ($originalPath) {
                Set-Location $originalPath
            }
        }
    }
    
    # 获取下载的文件列表
    hidden [array] GetDownloadedFiles([string]$tempDir) {
        # 定义视频文件扩展名
        $videoExtensions = '\.(mp4|mkv|flv|avi|mov|wmv|webm)$'

        # 1. 检查直接目录下是否有视频文件
        $files = Get-ChildItem -LiteralPath $tempDir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -match $videoExtensions }

        if ($files.Count -gt 0) {
            Write-Host "✓ 直接目录下找到 $($files.Count) 个视频文件" -ForegroundColor Green
            return $files
        }

        # 2. 直接目录下没有视频文件，查找子目录
        Write-Host "  直接目录下无视频文件，查找子目录..." -ForegroundColor Yellow
        $subDirs = Get-ChildItem -LiteralPath $tempDir -Directory -ErrorAction SilentlyContinue

        $movedCount = 0
        foreach ($subDir in $subDirs) {
            # 在子目录中查找视频文件
            $subFiles = Get-ChildItem -LiteralPath $subDir.FullName -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -match $videoExtensions }

            foreach ($subFile in $subFiles) {
                # 新文件名格式：子目录文件名_原文件名
                $newFileName = "$($subDir.Name)_$($subFile.Name)"
                $newFilePath = Join-Path $tempDir $newFileName

                # 如果目标文件已存在，先删除
                if (Test-Path -LiteralPath $newFilePath) {
                    Remove-Item -LiteralPath $newFilePath -Force
                }

                # 移动文件到 tempDir 并重命名（使用 -LiteralPath 避免特殊字符被当作通配符）
                Move-Item -LiteralPath $subFile.FullName -Destination $newFilePath -Force
                Write-Host "  ✓ 移动文件: $($subFile.Name) -> $newFileName" -ForegroundColor Green
                $movedCount++
            }
        }

        # 3. 重新获取 tempDir 中的视频文件（包括移动过来的）
        $files = Get-ChildItem -LiteralPath $tempDir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -match $videoExtensions }

        if ($files.Count -eq 0) {
            throw "BBDown 执行成功但未生成文件"
        }

        Write-Host "✓ 共 $($files.Count) 个视频文件 (从子目录移动了 $movedCount 个文件)" -ForegroundColor Green
        return $files
    }
    
    # 移动并重命名文件（格式：bvid_原文件名.后缀）
    hidden [bool] MoveAndRenameFiles([string]$bvid, [string]$tempDir, [string]$finalDir) {
        try {
            # 创建最终目录
            if (-not (Test-Path -LiteralPath $finalDir)) {
                New-Item -ItemType Directory -Path $finalDir -Force | Out-Null
            }
            
            # 获取临时目录中的所有文件
            $files = Get-ChildItem -LiteralPath $tempDir -File
            
            foreach ($file in $files) {
                # 拆分文件名和后缀
                $fileNameWithoutExt = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
                $extension = [System.IO.Path]::GetExtension($file.Name)
                
                # 新文件名格式：bvid_原文件名.后缀
                $newFileName = "$bvid`_$fileNameWithoutExt$extension"
                $targetPath = Join-Path $finalDir $newFileName
                
                # 移动文件（使用 -LiteralPath 避免特殊字符被当作通配符）
                Move-Item -LiteralPath $file.FullName -Destination $targetPath -Force
                Write-Host "  ✓ 移动并重命名: $newFileName" -ForegroundColor Green
            }
            
            Write-Host "✓ 视频已保存到: $finalDir" -ForegroundColor Green
            return $true
        }
        catch {
            Write-Error "移动文件失败: $_"
            return $false
        }
    }
    
    # 在输出目录中创建已下载视频文件的软链接
    hidden [void] CreateSymlinks([string]$bvid, [string]$finalDir) {
        # 获取 finalDir 中的所有视频文件
        $videoFiles = Get-ChildItem -Path $finalDir -File -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -match '\.(mp4|mkv|flv|avi|mov|wmv|webm)$' }

        if ($videoFiles.Count -eq 0) {
            Write-Host "  - 未找到视频文件，跳过创建软链接: $finalDir" -ForegroundColor Yellow
            return
        }

        foreach ($videoFile in $videoFiles) {
            # 软链接直接使用原文件名，放在输出目录根位置
            $symlinkName = $videoFile.Name
            $symlinkPath = Join-Path $this.OutputDir $symlinkName

            if (Test-Path -Path $symlinkPath) {
                Write-Host "  ✓ 软链接已存在，跳过: $symlinkName" -ForegroundColor Yellow
                continue
            }

            try {
                # 使用 PowerShell 原生 New-Item 创建符号链接（指向实际文件）
                $null = New-Item -Path $symlinkPath -ItemType SymbolicLink -Target $videoFile.FullName -Force
                Write-Host "  ✓ 创建软链接: $symlinkName -> $($videoFile.Name)" -ForegroundColor Green
            }
            catch {
                Write-Warning "创建软链接失败: $($_.Exception.Message)"
            }
        }
    }
    
    # 清理临时目录
    hidden [void] CleanupTempDirectory([string]$tempDir) {
        if (Test-Path -LiteralPath $tempDir) {
            Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    
    # 下载单个视频（重构版）
    hidden [bool] DownloadSingleVideo([string]$url, [int]$index) {
        Write-Host "`n========== [$index/$($this.TotalCount)] 下载视频 ==========" -ForegroundColor Cyan
        Write-Host "URL: $url" -ForegroundColor Yellow
        
        # 1. 提取 BV 号
        $bvid = $this.ExtractBvId($url)
        Write-Host "BV 号: $bvid" -ForegroundColor Gray
        
        # 2. 检查目标目录是否已存在且包含下载的文件（认为是已完成）
        $finalDir = Join-Path $this.OutputDir $bvid
        if (Test-Path $finalDir) {
            $existingFiles = Get-ChildItem -Path $finalDir -File -Recurse -ErrorAction SilentlyContinue
            if ($existingFiles.Count -gt 0) {
                Write-Host "✓ 目标目录已存在且包含文件，跳过: $finalDir" -ForegroundColor Yellow

                # 补创建软链接（防止之前下载时未创建）
                $this.CreateSymlinks($bvid, $finalDir)

                return $false
            }
        }
        
        # 3. 创建临时目录
        $tempDir = $this.GetOrCreateTempDirectory($bvid)
        
        try {
            # 4. 执行下载
            $downloadSuccess = $this.InvokeBBDownDownload($url, $tempDir)
            if (-not $downloadSuccess) {
                # 下载失败，记录日志并抛出异常
                $errorMsg = "下载失败: BBDown 返回失败状态 (BV: $bvid, URL: $url)"
                Write-Error $errorMsg
                throw [System.Exception]::new($errorMsg)
            }
            
            # 5. 验证下载结果（如果无文件会抛出异常）
            $this.GetDownloadedFiles($tempDir) | Out-Null
            
            # 6. 移动到最终目录并重命名
            $moveSuccess = $this.MoveAndRenameFiles($bvid, $tempDir, $finalDir)
            
            if (-not $moveSuccess) {
                $errorMsg = "移动文件失败 (BV: $bvid)"
                Write-Error $errorMsg
                throw [System.Exception]::new($errorMsg)
            }
            
            # 7. 创建软链接
            $this.CreateSymlinks($bvid, $finalDir)
            
            # 下载成功，返回 true
            Write-Host "✓ 下载成功: $bvid" -ForegroundColor Green
            return $true
        }
        catch {
            # 重新抛出异常，让调用者处理
            $errorMsg = "下载过程中发生错误: $_"
            Write-Error $errorMsg
            throw [System.Exception]::new($errorMsg, $_.Exception)
        }
        finally {
            # 7. 清理临时目录
            $this.CleanupTempDirectory($tempDir)
        }
    }
    
    # 下载所有视频
    [void] DownloadAll() {
        if ($this.BvList.Count -eq 0) {
            throw "BV 号列表为空，请先调用 LoadBvList()"
        }
        
        Write-Host "`n========== 开始批量下载 ==========" -ForegroundColor Magenta
        Write-Host "输出目录: $($this.OutputDir)" -ForegroundColor Cyan
        
        # 创建输出目录
        if (-not (Test-Path -LiteralPath $this.OutputDir)) {
            New-Item -ItemType Directory -Path $this.OutputDir -Force | Out-Null
            Write-Host "✓ 创建输出目录: $($this.OutputDir)" -ForegroundColor Green
        }
        
        # 重置计数器
        $this.CompletedCount = 0
        $this.FailedCount = 0
        $this.FailedList.Clear()
        
        # 遍历下载
        $index = 0
        foreach ($url in $this.BvList) {
            $index++
            
            if ([string]::IsNullOrEmpty($url)) {
                continue
            }
            
            $result = $this.DownloadSingleVideo($url, $index)
            
            if ($result) {
                # 下载成功
                $this.CompletedCount++
                
                # 等待 5 秒
                if ($index -lt $this.TotalCount) {
                    Write-Host "等待 5 秒..." -ForegroundColor Gray
                    Start-Sleep -Seconds 5
                }
            }
            else {
                # 已存在，跳过（不等待）
                Write-Host "→ 已跳过，不等待" -ForegroundColor Gray
            }
        }
        
        # 打印下载摘要
        $this.PrintSummary()
    }
    
    # 打印下载摘要
    hidden [void] PrintSummary() {
        Write-Host "`n========== 下载完成 ==========" -ForegroundColor Magenta
        Write-Host "✓ 总共: $($this.TotalCount)" -ForegroundColor Cyan
        Write-Host "✓ 成功: $($this.CompletedCount)" -ForegroundColor Green
        Write-Host "✗ 失败: $($this.FailedCount)" -ForegroundColor Red
        
        if ($this.FailedList.Count -gt 0) {
            Write-Host "`n失败的 BV 号:" -ForegroundColor Red
            foreach ($bvid in $this.FailedList) {
                Write-Host "  - $bvid" -ForegroundColor Red
            }
        }
        
        Write-Host "`n输出目录: $($this.OutputDir)" -ForegroundColor Cyan
    }
    
    # 设置输出目录
    [void] SetOutputDir([string]$path) {
        $this.OutputDir = $path
    }
    
    # 获取 BV 号列表
    [array] GetBvList() {
        return $this.BvList
    }
    
    # 获取下载统计
    [hashtable] GetStatistics() {
        return @{
            Total      = $this.TotalCount
            Completed  = $this.CompletedCount
            Failed     = $this.FailedCount
            FailedList = $this.FailedList
        }
    }
}

# 默认 BV 号列表（外界传入）
$DefaultBvList = @(
    "BV1JPZXYPEM7",
    "BV17dZ1YLEeL",
    "BV19JfKY8Em1",
    "BV1idZFYmE1S",
    "BV1AWXVYJEDQ",
    "BV1QMkBYgEo8",
    "BV1QMkBYgETo",
    "BV1hMkBYgEQ3",
    "BV1SZqXYeEBP",
    "BV1byqgY5E5d",
    "BV1PZqAYHEds",
    "BV1bqq7YwEAC",
    "BV1MGikYaEYi",
    "BV1xYizYnEP6",
    "BV1CWzQYdEpy",
    "BV17Q6FYzEyP",
    "BV17Q6FYzEJV",
    "BV1bnjQ6BETV",
    "BV1xnjf6QEF4",
    "BV1JPZXYPEM7",
    "BV1bnjQ6BETV",
    "BV1xnjf6QEF4"

)

$OutputDir = "./data/直播回放"

# 主程序入口
function Main {
    Write-Host "========== B站视频批量下载工具（Class 版本）==========" -ForegroundColor Magenta
    
    try {

        # 创建下载器实例
        $downloader = [SimpleDownloader]::new($OutputDir)
        
        # 加载 BV 号列表
        if ($BvListFile -and (Test-Path -LiteralPath $BvListFile)) {
            # 从文件加载
            $downloader.LoadBvListFromFile($BvListFile)
        }
        else {
            # 使用默认列表
            Write-Host "使用默认 BV 号列表" -ForegroundColor Yellow
            $downloader.LoadBvList($DefaultBvList)
        }
        
        # 开始下载
        $downloader.DownloadAll()
    }
    catch {
        Write-Error "程序执行失败: $_"
        exit 1
    }
}

# 脚本入口点
Main
