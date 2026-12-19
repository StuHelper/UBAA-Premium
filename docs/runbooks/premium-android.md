# UBAA Premium 的 Android 发布

[增强仓库](https://github.com/StuHelper/UBAA-Premium)只发布 `arm64-v8a` Android APK。应用名为 UBAA Premium，包名为 `cn.edu.ubaa.premium`，黑金图标只显示 UBAA。普通版与增强版可以同时安装，首次使用增强版需要单独登录。

## 日常只维护 dev

所有增强功能和原版更新先进入增强仓库的 `dev`。发布时让 `main` 快进到已验证的 `dev` 提交，避免两条分支分别改代码。

| 本地分支 | 跟踪分支 | 用途 |
|---|---|---|
| `premium-dev` | `stuhelper/dev` | 日常开发、合入原版的稳定更新 |
| `premium` | `stuhelper/main` | 只发布已验证的提交 |

在已经配置 `origin` 指向 [原仓库](https://github.com/BUAASubnet/UBAA)、`stuhelper` 指向 [增强仓库](https://github.com/StuHelper/UBAA-Premium) 的工作区，先确认没有未提交改动，再同步。合并时保留增强版提交，避免强制同步或使用 **Discard commits** 丢失自用功能。

```bash
git switch premium-dev
git pull --ff-only
git fetch origin main
git merge --no-edit origin/main
just check-fast push
git push stuhelper premium-dev:dev
```

在开发分支的检查通过后，推进发布分支。若快进失败，先回到开发分支核对并合入远端变更，避免覆盖他人提交。

```bash
git switch premium
git pull --ff-only
git merge --ff-only premium-dev
just check-fast push
git push stuhelper premium:main
git switch premium-dev
```

## 发布 APK

1. 打开 [UBAA Premium · 发布 APK](https://github.com/StuHelper/UBAA-Premium/actions/workflows/premium-apk.yml)，点击 **Run workflow**，选择 `main`。默认发布，取消勾选时只保留签名构建产物。
2. 成功后从 [最新 Release](https://github.com/StuHelper/UBAA-Premium/releases/latest) 下载以 `-arm64-v8a.apk` 结尾的安装包，仅适用于支持 64 位 ARM 应用的系统。试构建时从本次运行的 `UBAA-Premium-…` 产物下载，签名产物保留 14 天。`unsigned-apk-…` 是签名前的中间文件，不能直接安装。
3. 更新时直接安装新版 Premium APK。工作流不上传商店、普通版下载页或云盘，也不注入普通版的更新服务配置，避免把两个版本的更新混在一起。

首次发布沿用 [version.toml](../../version.toml) 的版本、构建号和标签，例如 `2.3.0`、`2300`、`v2.3.0`。同一版本再次发布时，应用版本保持不变，标签追加 `-r1`、`-r2`，构建号相应递增。同步到新版本后按新版本重新计算。两个仓库的同名标签指向各自的代码，拉取增强仓库时使用 `--no-tags` 避免混淆。

## 独立签名

[工作流](../../.github/workflows/premium-apk.yml)把编译、签名、安装验证、发布分成四个阶段。只有签名作业使用限于 `main` 的 `premium-android` 环境。环境中保存专用 PKCS#12 文件的 Base64 值 `PREMIUM_ANDROID_KEYSTORE_BASE64` 和密码 `PREMIUM_ANDROID_STORE_PASSWORD`。密钥别名为 `ubaa-premium`。沿用 Premium 首版的独立证书和 APK Signature Scheme v2、v3。签名后校验[公开证书指纹和安装包内容](../../scripts/release/premium_apk.py)，防止误发原版或混入其他架构。

发布前，工作流分别在 Android 11、16、17 的[临时模拟器](../../scripts/release/premium-install.sh)上验证签名包能首次安装。有上一版正式包时，还会从该版本覆盖升级并检查构建号与 ABI。安装验证不启动应用。

Release 只上传签名 APK，校验文件留在构建产物内。手机提示缺少开发者证书或软件包无效时，可将下载文件的 SHA-256 与 GitHub 提供的附件摘要核对。即使大小相同，内容也可能损坏。校验值不一致时重新下载，保留已安装的旧版和本地数据。校验通过但仍无法安装时，记录系统版本及安装错误码。

本机密钥库和密码文件保存在被 Git 忽略的 `.sign/android/premium/`。请单独加密备份，切勿提交或放入构建产物。删除工作目录或执行 `git clean -fdx` 会丢失本地材料。更换签名密钥会影响现有用户升级。

在已按[开发环境](../development/setup.md)准备 Android 和固定 Flutter 工具链的 Linux 机器上，可在增强版根目录进行本地首次构建。签名材料仅交给签名步骤。重发时把两个命令中的 `0` 一起换成修订号。

```bash
source scripts/tools/versions.env
export ANDROID_BUILD_TOOLS
python3 scripts/release/premium_apk.py build 0
python3 scripts/release/premium_apk.py sign 0
```

本地成品在 `dist/premium/`，上述命令不会上传任何文件。
