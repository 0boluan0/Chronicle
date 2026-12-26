<p align="center">
  <img src="Chronicle/Assets.xcassets/Journal.appiconset/Journal-256.png" width="80" height="80" alt="">
</p>
<h1 align="center">Chronicle</h1>
<p align="center"><strong>今天学了多久？哪门课花的时间最多？</strong></p>
<p align="center">Chronicle 在 Mac 菜单栏里自动记录用时，按课程和项目整理。<br>不用开计时器，也不用每天回来打卡。</p>
<p align="center">
  <a href="https://github.com/0boluan0/Chronicle/releases/latest"><strong>下载 Mac 版</strong></a>
  &nbsp; · &nbsp; <a href="README.md">English</a>
  &nbsp; · &nbsp; <a href="docs/releases/v1.2.3.md">新版变化</a>
  &nbsp; · &nbsp; <a href="docs/time-estimates.md">估算原理</a>
  &nbsp; · &nbsp; <a href="docs/privacy-and-permissions.md">隐私与权限</a>
</p>

> **安装前请注意**　[1.2.3](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.3) 已用 Developer ID 签名，尚未通过 Apple 公证。Gatekeeper 检查未通过。请先阅读发布页的验证结果和 [Apple 安全说明](https://support.apple.com/zh-cn/102445)。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/v1.2.3/overview-zh-Hans-dark.png">
    <img src="docs/images/v1.2.3/overview-zh-Hans.png" width="804" alt="一天的时间概览。学习与练习 3 小时 40 分，项目工作 2 小时 10 分。下方按小时、课程和活动类型分别展示。">
  </picture>
</p>
<p align="center"><sub>示例数据　·　4 月 14 日，周二　·　活跃 6 小时 55 分　·　空闲 10 分</sub></p>

## 这 3 小时 40 分，花在了哪儿？

上午 9 点打开 **ST447** 的讲义，10 点半切到邮件。Chronicle 把这 **90 分钟** 记在 ST447 名下。接下来回邮件的 20 分钟单独归入「日常事务」。

再加上 1 小时机器学习、40 分钟量子力学和 30 分钟 Anki 练习，就是今天的学习时间。下午还做了 2 小时 10 分的 Atlas 项目。

| 概览里的数字 | 这一天包含哪些活动 | 用时 |
| --- | --- | ---: |
| 学习与练习 | 三门课和 Anki | **3 小时 40 分** |
| 项目工作 | Atlas | 2 小时 10 分 |
| 合计 | 三门课、Anki 和 Atlas | **5 小时 50 分** |
| 深度工作 | 三门课和 Atlas | 5 小时 20 分 |

把指针移到「学习与练习」，再移到「深度工作」，就能看到两次都亮起的课程时段。这两项有重叠。要算学习加项目，看「合计」即可。深度工作按活动类型估算，无法衡量专注程度。

<details>
<summary><strong>展开三门课的起止时间和分类依据</strong></summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/v1.2.3/records-zh-Hans-dark.png">
    <img src="docs/images/v1.2.3/records-zh-Hans.png" width="660" alt="课程与研究共 3 小时 10 分。三条记录分别来自 Safari、预览和 Safari，每段都保留起止时间和分类依据。">
  </picture>
</p>

在主窗口按 **⌘0** 打开「时间概览」。点「课程与研究」就能核对上图的三段记录。点课程名、时长或某一小时的柱形，也能打开对应的时段。

「时间分配」的彩色横条包含全部 **7 小时 05 分**，每秒只算一次。点横条或「全部明细」可以查看所有记录，包括休闲、未分类和空闲时间。

如果某条尚未复盘的记录分错了类，点「修改」。勾选「下次自动归到这一类」后，规则仅对同一应用里标题完全相同的窗口生效。

</details>

## 设置一次，一个月后再来看

1. **让 Chronicle 留在菜单栏。** 选中「登录时启动 Chronicle」，下次登录也会继续记录。关闭主窗口不影响记录，退出应用会停止。
2. **选择要记录标题的应用。** 默认按应用和用时统计。想区分 Safari 里的不同课程，在「设置 → 隐私」中添加浏览器，打开「记录所选应用的标题」，选择「完整标题」，并授予辅助功能权限。标题可能包含私人信息。只添加你信任的应用。「隐私指纹」可以匹配相同标题，无法读出新课名。
3. **想看时再打开。** 点菜单栏图标看今天的学习用时。打开「时间概览」按天、周、月或年回看。写周报时，选「周 → 周报素材」查看各门课和每天的用时。复制的文本省略窗口标题和私人笔记。分享前请核对课程、项目和应用名称。

<details>
<summary><strong>离开电脑、安静读书、跨周查看时，怎么算？</strong></summary>

**离开电脑。** 按默认设置，离开未锁屏的 Mac 8 分钟，前 5 分钟可能仍计入当前应用，后 3 分钟算空闲。媒体播放和「保持活跃」规则可能延长计时。锁屏或暂停记录可以立即结束当前时段。

**安静读书。** 在支持的浏览器或阅读应用里学习至少 1 分钟，短暂空闲后回到同一应用和标题，最多 16 分钟的空闲可计为阅读。可以在「时长怎么算？」里关闭这项估算。

**离线工作。** 用「补记时间」记下离开电脑做的事，稍后在「待复盘」里整理。时间概览只汇总这台 Mac 上保留的自动记录。没有记录的时段会留白。

**一周的起点。** 概览和周报素材跟随 Mac 设置。「导出」里的每周总结固定从周一到周日。对照时先看两份预览的起止日期。

</details>

## 安装与备份

支持 macOS 14 及以上版本，适用于 Apple 芯片和 Intel Mac。在[发布页](https://github.com/0boluan0/Chronicle/releases/tag/v1.2.3)下载磁盘映像和同名的 `.sha256` 文件，在两个文件所在的文件夹运行以下命令。

```sh
shasum -a 256 -c Chronicle-v1.2.3.dmg.sha256
```

校验值只能确认文件与发布版本一致。请留意上方的安装提醒。升级前先备份历史记录、退出 Chronicle，再将磁盘映像里的应用拖到「应用程序」。

Chronicle 不截屏、不记录按键内容、不索引文档，也不会上传活动历史。本机数据库使用 SQLCipher 加密，密钥保存在钥匙串里。换 Mac 前，在「设置 → 隐私」中创建并验证便携式档案，单独保管口令。导出的 Markdown 和 CSV 是明文文件，请留意保存位置。

[备份与恢复](docs/data-safety.md) · [升级指南](docs/migrations-and-upgrades.md) · [开发与贡献](CONTRIBUTING.md) · [MIT 许可证](LICENSE) · [第三方声明](Chronicle/Resources/ThirdPartyNotices.md)
