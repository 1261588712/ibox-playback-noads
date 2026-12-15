# iBox 播放前激励广告 · 实验版 dylib 工程

**适配目标：本次提供的 iBox 2.5.1 / build 1，iOS 15，arm64（包括 iPhone 13 Pro）。**

状态：**GitHub Actions 已成功编译，模拟 Hook、身份保护及 macOS 非目标宿主动态加载测试通过。尚未进行 iOS 真机注入或去广告测试。**

详见 [构建与测试结果](BUILD-RESULT.md)。

## 做什么、没做什么

这不是将猜测的 `rewardSuccess` 属性设为 true，也不伪造广告 SDK 的奖励回调。

静态反汇编发现：

- 视频相关路径调用 `0x100c09290`。
- 该函数调用一个 ObjC 类方法 `getKey1:now:`，返回类型为 32 位 `int`。
- 在 `0x100c09380` 比较查询值；值大于 0 时直接返回 1。
- 否则在 `0x100c09408` 进入本地时间记录检查 `0x100c07c28`。
- 本地检查读取 MMKV 两个毫秒时间值，检查日期，并要求结束减开始大于 4999 毫秒。

本插件仅将 **这个查询方法** 替换为返回 1。这样应能使已识别的本地广告条件通过；**是否覆盖每个播放入口、是否仍有其他拦截，尚未测试**。不删除 SDK，不保证去除开屏、横幅、片源内嵌广告或网页广告，也不会生成付费网盘/影视会员。

只更改当前进程的方法实现，不写权益记录、不发奖励上报、不改主程序指令、不需要 Substrate/Substitute 或额外私有权限。

## 无 Mac：用 GitHub 编译

1. 将此目录的内容上传到你自己的 GitHub 仓库，放在默认分支的**仓库根目录**，不要再套一层文件夹。
2. 必须包含 `.github/workflows/build.yml`。Windows 默认可能隐藏点号目录；如果上传时遗漏，在 GitHub 新建文件，文件名完整填写 `.github/workflows/build.yml`，粘贴本包对应内容。
3. 打开仓库 **Actions → Build iBox Playback NoAds (experimental) → Run workflow**。
4. 推送源码可自动触发构建，也可手动运行。工作流在 macos-15-intel 上运行模拟类、身份保护及非目标宿主加载测试，再交叉编译并临时签名 arm64 / iOS 15 动态库。
5. 打开该次运行详情，在 **Artifacts** 下载 `iBoxPlaybackNoAds-arm64-iOS15-experimental`，解压取出 `iBoxPlaybackNoAds.dylib`。
6. 如果红叉失败，把失败步骤的完整报错发回，不要将失败构建当成可用文件。

不需要上传 IPA、证书、账号、Cookie、Token，也不需要配置 GitHub Secrets。本工程仅上传生成的动态库和构建信息。

手动触发流程要求工作流在默认分支，参考 [GitHub 文档](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow)。工作流使用官方 [checkout](https://github.com/actions/checkout) 与 [upload-artifact](https://github.com/actions/upload-artifact)，版本会随上游变化。

## 注入与回退

TrollStore 不是自动扫描并注入任意 dylib 的工具。需要你现有的 IPA 注入工具，把动态库嵌入应用并添加加载依赖，然后再用 TrollStore 安装修改后的 IPA。这里没有执行注入或安装，也没有提供改包成品。

- 保留原始 IPA 和重要应用数据。不要靠卸载应用来排查，因为可能丢失容器数据。
- 只注入这一份库做首次测试，不要同时装其他去广告插件。
- 若出现闪退，用**未注入的原包**恢复安装；回退是否保留数据取决于实际工具及安装方式，请先备份。
- 构建产物的临时签名仅用于构建检查，不代表 App Store 签名或设备已信任它。

## 样本保护

本插件核对：

1. ARM64 主程序，LC_UUID 为 `C21202F0-648D-3227-827F-1CACB208CB6B`。
2. `getKey1:now:` 原实现必须位于主程序基址加 `0x89c4`。
3. 原实现的全部 100 字节必须与样本相同。
4. 方法必须由该类自己声明，类型编码为 `i32@0:8@16@24`，且只有一个符合的类。

不满足条件时跳过，不按相似类名盲目修改。它不是全文件完整性校验：其他程序区域发生变化时也可能通过这些检查。

启动会输出固定的 `NSLog`，前缀 `[iBoxPlaybackNoAds]`：

- `INSTALLED`：已替换本地查询，**不代表已验证视频可播放**。
- `SKIPPED`：检查失败，未安装 Hook。

日志不包含账号、密钥、传入参数，也没有远程上传。需要能查看进程日志的工具读取；工程没有另外提供手机内日志界面。

## 真机验证清单

- 打开应用后，直接点一部视频的一个剧集。
- 测试切换下一集、退出重进、前后台切换。
- 区分应用弹窗与视频流自带广告。
- 如依然提示观看广告，提供提示截图和上述日志状态；不要提供登录凭证。

## 文件

- `src/PlaybackNoAds.m`：动态库源码。
- `src/SampleBytes.h`：当前样本方法原始字节，仅作校验。
- `tests/HookTests.m`：模拟类方法及样本身份保护测试，不能替代真机测试。
- `tests/LoadSmoke.m`：macOS 非目标宿主动态加载测试。
- `evidence-disassembly.txt`：支撑判断的静态反汇编。
- `tests/check_sample.py`：本地原始 IPA/Player 校验，可选，不在云端接收样本。
- `build.sh`：Apple 工具链编译与测试。
- `.github/workflows/build.yml`：手动触发云端构建。

原 IPA SHA-256：`1b10b9d0547211a6d1fb57c7de469afbcdbca315e9edec12ba7ebd4cac5456fd`。
本库只针对该样本，不保证相同版本号的其他发行包可用。
