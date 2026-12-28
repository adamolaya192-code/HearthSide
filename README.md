<p align="center"><img src="docs/icon.png" width="112" alt="炉边记牌图标"></p>
<h1 align="center">炉边记牌 HearthSide</h1>
<p align="center">Mac 上的炉石传说记牌器，专为标准模式做的原生应用。</p>
<p align="center"><a href="../../releases/latest"><b>下载最新版</b></a> · <a href="#安装">安装</a> · <a href="#第一次使用">第一次使用</a> · <a href="#常见问题">常见问题</a> · <a href="CHANGELOG.md">更新记录</a></p>

![对局中的样子：左边是对手出过的牌，右边是自己的牌库和 AI 建议](docs/match.jpg)

对局时，左边显示对手打过的牌，右边显示你牌库里还剩什么。打完自动存战绩。只读游戏写在本机的日志，不改游戏，也不读内存。

> 图片里的战绩、时间和套牌名都是示例。标着「示意图」的是照着系统或游戏画的，和你看到的可能略有不同。

## 能做什么

- **记牌**：余牌、手牌、已使用的牌，对手每回合打了什么。对手发现或生成的牌会标「衍」，方便判断对方带了什么。
- **回合倒计时和胜率**：这回合还剩多久，这套牌的胜率，以及对当前职业的胜率。
- **场攻提示**：你现在至少能打对面多少、对面场上能打你多少，够斩杀时变成金色。
- **奥秘推测**：列出对手的奥秘可能是哪几张、做什么会触发，排除掉的变灰。
- **悬停看牌**：鼠标停在任意一行，旁边就出现卡面。会「发现」或「随机获取」的牌，还会列出能拿到什么、机会多大。
- **战绩统计**：按套牌和对手职业看胜率。
- **AI 分析（可选）**：用你自己的 ChatGPT 或 Claude Code 账号，告诉你这回合怎么打、对手大概率是什么卡组、整局该抢攻还是先守。
- **AI 克制（可选）**：贴上对手的套牌代码，让 AI 配一套克制它的牌，并讲清打法。

| 悬停看这张牌能发现什么 | 主窗口 |
| --- | --- |
| ![悬停时列出能发现的牌和机会](docs/related.jpg) | ![主窗口](docs/main.jpg) |
| **战绩统计** | **AI 克制** |
| ![按套牌和职业看胜率](docs/stats.jpg) | ![AI 配的克制卡组和打法](docs/counter.jpg) |

## 使用前确认

- Apple 芯片的 Mac（M1 或更新），macOS 14 或更新版本。不支持 Intel 芯片。
- 炉石传说装在默认位置 `/Applications/Hearthstone`。
- 只支持**标准模式**（天梯、休闲、好友对战）。狂野、竞技场和酒馆战棋不会显示浮窗。
- 界面和卡牌都是简体中文。

## 安装

每一步都有图，图上红圈里的数字对应文字里的 ①②③。

### 1. 下载

打开 [Releases](../../releases/latest)，在「Assets」下面点 ① `HearthSide-版本号.zip`。

<p><img src="docs/steps/install-1-download.jpg" width="640" alt="在 Assets 里点 HearthSide 的 zip 文件"></p>

### 2. 放进「应用程序」

① 双击下载的文件解压，② 把「炉边记牌」拖进「应用程序」。

<p><img src="docs/steps/install-2-drag.jpg" width="760" alt="双击解压，再把炉边记牌拖进应用程序"></p>

### 3. 第一次打开

双击「炉边记牌」，会提示无法验证，因为这个应用没有购买苹果的开发者签名。① 点「完成」。② 打开「系统设置 → 隐私与安全性」，③ 在页面下方点「仍要打开」。④ 再点一次「仍要打开」，输入这台 Mac 的登录密码。以后直接双击就能打开。

<p><img src="docs/steps/install-3-open.jpg" width="800" alt="点完成，到隐私与安全性里点仍要打开，再确认一次"></p>

不放心的话，可以看完代码后[自己构建](#自己构建)。

## 第一次使用

### 1. 打开游戏日志（只做一次）

记牌器靠游戏日志工作。先看主窗口右上方，① 写着「未开启日志」才需要做这一步。

<p><img src="docs/steps/start-1-check.jpg" width="760" alt="主窗口右上方显示未开启日志"></p>

先退出炉石。② 按 Command + 空格，输入「终端」，按回车打开它。③ 粘贴下面整段，按回车。④ 看到「已开启日志」就成功了。

```bash
f=~/Library/Preferences/Blizzard/Hearthstone/log.config
if [ -e "$f" ]; then echo "已经有 log.config，没有改动"; else
mkdir -p "$(dirname "$f")"
printf '[%s]\nLogLevel=1\nFilePrinting=true\nConsolePrinting=false\nScreenPrinting=false\nVerbose=true\n' Power Decks > "$f"
echo "已开启日志"; fi
```

<p><img src="docs/steps/start-1-terminal.jpg" width="760" alt="打开终端，粘贴命令，看到已开启日志"></p>

如果显示「已经有 log.config，没有改动」，检查一下里面的内容：① 在访达里点「前往 → 前往文件夹…」，② 输入 `~/Library/Preferences/Blizzard/Hearthstone`，按回车。③ 右键点 `log.config`，选「打开方式 → 文本编辑」。确认有 ④ `[Power]` 和 ⑤ `[Decks]` 两段，每段都有 `FilePrinting=true`。

<p><img src="docs/steps/start-1-existing.jpg" width="800" alt="用文本编辑打开 log.config，检查 Power 和 Decks 两段"></p>

### 2. 开启长日志（建议）

游戏默认只记 10 MB 日志，连打几局后会中断。先退出炉石，① 点右上角的齿轮，② 点「开启长日志」，③ 点「完成」。

<p><img src="docs/steps/start-2-longlog.jpg" width="480" alt="点齿轮，再点开启长日志，最后点完成"></p>

### 3. 调好浮窗位置

① 点主窗口右下角的「预览浮窗」。

<p><img src="docs/steps/start-3-open.jpg" width="520" alt="点右下角的预览浮窗"></p>

② 把两侧的浮窗分别拖到合适的位置，③ 点「结束预览」，位置会自动记住。

<p><img src="docs/steps/start-3-preview.jpg" width="800" alt="拖动两侧浮窗，再点结束预览"></p>

想改大小或不透明度：④ 点齿轮，⑤ 拖动滑块。

<p><img src="docs/steps/start-3-size.jpg" width="480" alt="点齿轮，拖动浮窗缩放和不透明度"></p>

### 4. 开始对局

① 点「启动炉石」，或者照常打开游戏。② 确认「自动浮窗」是打开的。进入标准对局后浮窗自动出现，切出游戏时自动收起。鼠标点击会穿过浮窗，不影响操作游戏。

<p><img src="docs/steps/start-4-launch.jpg" width="520" alt="点启动炉石，并确认自动浮窗已打开"></p>

### 快捷键

| 快捷键 | 作用 |
| --- | --- |
| Control + Option + H | 显示或隐藏浮窗 |
| Control + Option + L | 解锁后拖动浮窗，再按一次锁定 |

<p><img src="docs/steps/shortcuts.jpg" width="760" alt="键盘上 Control、Option、H 和 L 的位置"></p>

## 使用 AI 功能

两个 AI 功能都是可选的，不用也能正常记牌。

### 1. 接上你的 AI

先装好 [ChatGPT](https://openai.com/chatgpt/download/) 或 [Claude Code](https://claude.com/claude-code)，并登录你自己的账号。然后在主窗口 ① 点左侧的「AI 克制」，② 点右边写着 AI 名字的按钮。

<p><img src="docs/steps/ai-1-open.jpg" width="760" alt="点 AI 克制，再点右边的 AI 按钮"></p>

③ 显示「可以用」就好了。写着「还没登录」时，ChatGPT 直接打开它登录；Claude Code 就 ④ 点「复制命令」，粘贴到「终端」里按回车登录。登录完 ⑤ 点「重新检查」。

<p><img src="docs/steps/ai-1-status.jpg" width="420" alt="看到可以用就行，没登录就复制命令登录，再点重新检查"></p>

### 2. AI 分析：对局中告诉你怎么打

① 点齿轮，② 勾选「对局中的 AI 分析」，③ 选什么时候分析。「自动分析」轮到你就自己开始；「点击分析」点一下才分析一次，最省额度。

<p><img src="docs/steps/ai-2-switch.jpg" width="480" alt="点齿轮，勾选对局中的 AI 分析，再选自动或点击"></p>

对局时，④ 把鼠标停在「看建议」上，旁边就显示这回合怎么打。

<p><img src="docs/steps/ai-2-advice.jpg" width="520" alt="鼠标停在看建议上，旁边显示打法"></p>

### 3. AI 克制：配一套克制对手的牌

① 点左侧的「AI 克制」。先复制对手的套牌代码，② 点「粘贴」，③ 点「开始分析」。

<p><img src="docs/steps/ai-3-ask.jpg" width="760" alt="点 AI 克制，粘贴代码，开始分析"></p>

分析完，④ 点「复制代码」，回到炉石新建套牌就能导入。⑤ 以前的结果在「历史记录」里。

<p><img src="docs/steps/ai-3-answer.jpg" width="760" alt="复制新卡组的代码，或打开历史记录"></p>

### 4. 换 AI 和模型

① 点齿轮，② 点「用哪个 AI 和模型」右边的按钮。③ 选 AI，④ 选要改的是「AI 克制」还是「对局分析」，⑤ 选模型，右边写着大约要等多久。没有勾选「对局中的 AI 分析」时，齿轮里的这个按钮是灰的，可以在「AI 克制」页面右边点同样的按钮。

<p><img src="docs/steps/ai-4-model.jpg" width="480" alt="点齿轮，打开选择窗口，选 AI、用途和模型"></p>

需要知道的：

- 用的是**你自己账号的额度**。自动分析一局大约问 10 到 20 次。
- 分析时，会把当时的场面、手牌、余牌、打过的牌，以及以前遇到的相似对手打过哪些牌，发给你选的那家公司。不发昵称、战绩、套牌代码和原始日志。
- AI 的建议不一定是最好的打法，请当作参考。Claude Code 只用模拟的服务器测试过，遇到问题欢迎反馈。
- 是否允许在对局中使用这类辅助，请自行了解游戏的规则。

## 常见问题

### 没有浮窗

先确认打的是标准模式，① 「自动浮窗」已打开，再切回炉石。浮窗跑到屏幕边上时，② 点齿轮，③ 点「恢复自动排布」。

<p><img src="docs/steps/faq-overlay.jpg" width="480" alt="打开自动浮窗，或在齿轮里恢复自动排布"></p>

### 没有认出套牌

在炉石里 ① 打开「我的收藏」，点开这套牌，② 点最上方的英雄头像，③ 点「复制」。

<p><img src="docs/steps/faq-copy.jpg" width="760" alt="在我的收藏里点开套牌，复制代码"></p>

回到记牌器，④ 点主窗口右下角的「导入套牌」，⑤ 点「粘贴」，⑥ 点「导入」。

<p><img src="docs/steps/faq-import.jpg" width="480" alt="点导入套牌，粘贴，再点导入"></p>

### 出现「未收录的新卡」

① 点齿轮，② 点「检查更新」。新卡刚上线时，数据可能要过几小时才有。

<p><img src="docs/steps/faq-update.jpg" width="480" alt="点齿轮，在卡牌数据处点检查更新"></p>

### 显示「未记完」

日志写满了，这局的输赢没有读到。① 点开这局，② 点「记为落败」或「记为胜利」。再按[第一次使用的第 2 步](#第一次使用)开启长日志，以后就不会了。

<p><img src="docs/steps/faq-result.jpg" width="760" alt="点开未记完的对局，补记输赢"></p>

### 卡牌图片出得慢

第一次看的牌要下载，之后读本机的。用手机热点时不会提前下载。

### 怎么更新

先按[安装](#安装)的第 1 步下载新版并解压。① 点屏幕顶部菜单栏的记牌器图标，选「退出炉边记牌」。② 把新版拖进「应用程序」，③ 点「替换」。战绩和设置都会保留。

<p><img src="docs/steps/faq-replace.jpg" width="800" alt="退出旧版，把新版拖进应用程序，点替换"></p>

### 怎么卸载

先退出炉石，① 点齿轮，② 点「恢复原设置」。

<p><img src="docs/steps/uninstall-1.jpg" width="480" alt="点齿轮，再点恢复原设置"></p>

③ 从菜单栏退出炉边记牌，④ 把它从「应用程序」拖进废纸篓。

<p><img src="docs/steps/uninstall-2.jpg" width="760" alt="退出应用，再拖进废纸篓"></p>

想把战绩也清掉：⑤ 在访达里点「前往 → 前往文件夹…」，⑥ 输入 `~/Library/Application Support`，按回车，⑦ 把里面的 `HearthSide` 文件夹拖进废纸篓。卡牌图片在 `~/Library/Caches`，用同样的办法删掉那里的 `HearthSide`。

<p><img src="docs/steps/uninstall-3.jpg" width="800" alt="前往资源库文件夹，把 HearthSide 拖进废纸篓"></p>

## 隐私

- 不需要录屏、辅助功能权限，也不需要登录任何账号。
- 战绩只存在你的电脑上：`~/Library/Application Support/HearthSide`。
- 默认只为两件事联网：下载卡牌图片，以及你点「检查更新」时下载公开的卡牌数据，来源都是 [HearthstoneJSON](https://hearthstonejson.com/)。开启 AI 功能后，才会把上面写的内容发给你选的 AI。

## 自己构建

需要 Python 3 和 Xcode 命令行工具，不依赖其他库。先下载这个页面的代码并解压，然后在「终端」里 ① 安装命令行工具（装过可以跳过），② 进入代码文件夹，③ 开始构建：

```bash
xcode-select --install
cd ~/Downloads/HearthSide-main
python3 build.py
```

④ 构建好的应用在 `build/` 里。用 `python3 build.py install` 可以直接装到 `~/Applications`，更新前先退出旧版。

<p><img src="docs/steps/build.jpg" width="760" alt="在终端里构建，最后一行是应用的位置"></p>

<details>
<summary>代码结构和测试</summary>

游戏日志由 `LogFeed` 增量读取，`Engine` 解析成每张牌的位置，`Session` 和 `Reader` 管理多局并存入 SQLite，`AppState` 再交给主窗口（`Dashboard`）和浮窗（`Overlay`）。

不依赖日志的测试可以直接跑，例如：

```bash
swiftc -swift-version 5 -O Sources/{Models,Catalog,Engine,LogFeed}.swift Tests/EngineCheck.swift -o /tmp/EngineCheck && /tmp/EngineCheck
```

`python3 build.py check` 是界面测试，会弹窗并切全屏，约一分半钟，需要本机有打过的标准对局。另有几组测试要用真实对局的日志，里面有玩家昵称，所以没有公开。

更换应用自带的卡牌数据：`python3 Tools/update_cards.py <构建号>`。

</details>

## 版本规划

版本号写成 `主版本.次版本.修订`，例如 1.10.0：

| 变化 | 什么时候变 | 更新时要注意 |
| --- | --- | --- |
| 修订（1.10.**1**） | 修问题、更新自带的卡牌数据 | 直接替换 |
| 次版本（1.**11**.0） | 新增功能或调整界面 | 直接替换，战绩和设置保留 |
| 主版本（**2**.0.0） | 改了数据格式，或不再支持旧系统 | 先看更新记录里的说明 |

每个版本都有对应的标签和 [Release](../../releases)，改了什么写在 [更新记录](CHANGELOG.md) 里。游戏出新卡时，不用等新版，在应用里点「检查更新」就行。

## 已知限制

- 对手拿走或改变没有公开的牌时，余牌可能多列几张，会有提示。
- 对局中断线重连，可能被当成新的一局。
- 场攻提示不算没抽到的牌和随机效果，所以写「至少」。没显示「能斩杀」时，仍然值得自己看一眼。
- 关联牌和奥秘按卡牌文字推算，机会按每张牌出现的可能相同来估算。

## 反馈

打开 [Issues](../../issues)，① 点「New issue」。请写上版本号、macOS 版本、第几回合和当时打出的牌。**不要直接上传 `Power.log`**，里面有你和对手的昵称。

<p><img src="docs/steps/feedback.jpg" width="640" alt="在 Issues 页面点 New issue"></p>

## 许可和声明

代码按 [MIT 许可](LICENSE) 开源。卡牌的名称、文字和图片版权归暴雪娱乐所有，不在 MIT 许可范围内。卡牌数据和图片来自 [HearthstoneJSON](https://hearthstonejson.com/)。主窗口顶部的背景图由 AI 生成。

这是玩家自制的非官方工具，与暴雪娱乐没有关系，也没有得到其认可。Hearthstone 和炉石传说是暴雪娱乐的商标。
