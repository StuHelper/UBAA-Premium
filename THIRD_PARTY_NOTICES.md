# UBAA Premium 第三方声明

Premium 自有新增内容的著作权归 StuHelper 所有（Copyright © 2026 StuHelper）。包含本声明的 UBAA Premium 整体作品依 [GNU Affero 通用公共许可证第 3 版](LICENSE)（`AGPL-3.0-only`）分发。[第 7 条第 a 项补充条款](LICENSE-ADDITIONAL.md)仅适用于相应权利人有权且已授权附加该条款的 Premium 新增材料。上游代码、独立组件和其他材料保留各自的版权声明、许可条件及免责声明。

本声明记录来源、修改和分发时须核对的事项。引用项目名称、列出来源或收录文件，均不代表相关权利人认可本项目，也不单独授予商标、标志或其他素材的使用权。

## 上游 UBAA 与既有版本

- **UBAA 2 和此前的 Premium 版本。** 本项目基于 [BUAASubnet/UBAA](https://github.com/BUAASubnet/UBAA) 修改。引入本次许可变更前同步的[上游提交](https://github.com/BUAASubnet/UBAA/commit/784bc50e99a090306e466674ad285417c1f44b0d)及 Premium 标签 `v2.3.0`、`v2.3.0-r1`、`v2.4.1` 的根许可证均载明 Copyright (c) 2026 MooreFoss。见[原 MIT 许可全文](docs/licenses/ubaa-upstream-MIT.txt)。本次变更不撤销此前已依 MIT 授予的权利。既有副本按取得时适用的条款使用，后续新增内容的许可范围另依相应版本确定。
- **UBAA v1。** [v1.8.0 源码](https://github.com/BUAASubnet/UBAA/tree/1f4b8f8412272b6a423d4ad92b396e3db721e6f3)载明 Copyright (c) 2026 BUAASubnet，见[原 MIT 许可全文](docs/licenses/ubaa-old-MIT.txt)。除认证、WebVPN、会话和数据结构的对照外，Android 桌面课表曾移植该版的 `WidgetRenderer.kt`、布局、背景和组件元数据，随后调整了数据模型、日期处理及周课表布局。座位图的来源与署名另见下文。
- **Flutter 绑定。** [ubaa_bindings 自带的 MIT 声明](packages/ubaa_bindings/LICENSE)载明 Copyright (c) 2026 BUAASubnet。保留该声明，另行核对生成绑定所对应的代码及随包原生库的许可。目录内的 Cargokit 另有声明。

## 协议参考

以下项目用于对照协议行为，相关实现及参考范围见[协议来源对照](docs/protocol/README.md)。此处列明参考来源，不表示随应用分发了两个项目的完整程序。

| 来源 | 参考范围 | 版权及许可 |
| --- | --- | --- |
| [fontlos/buaa-api](https://github.com/fontlos/buaa-api/tree/a63712fa2ae0a6c8066197063ddee98e3a6b5b81) | Direct 与 WebVPN 登录入口、表单、风险提示后继续登录、用户中心、Cookie 作用域及替换规则、WebVPN 协议段 | Copyright (c) 2024 Fontlos，[MIT 全文](docs/licenses/buaa-api-MIT.txt) |
| [CoolwindHF/Auto-BUAA-icw](https://github.com/CoolwindHF/Auto-BUAA-icw/tree/dca5fcacc57136b906f4ff1140b3c6df276a40f1) | 财务收入认证、票据交换、分页和字段映射 | Copyright (c) 2025-2026 CoolwindHF，[MIT 全文](docs/licenses/auto-buaa-icw-MIT.txt) |

## 随源码保留的构建工具与插件

### Cargokit

[本地副本](packages/ubaa_bindings/cargokit/)随 Flutter Rust Bridge 集成模板引入。[来源清单](packages/ubaa_bindings/cargokit/UPSTREAM.json)记录的上游基准为 [irondash/cargokit 的固定提交](https://github.com/irondash/cargokit/tree/ec49f0ee89744a8e80ee8df764bfb1faea95319b)。本地修改涉及 OHOS 构建及动态库打包、Windows 路径、Android 架构和 SDK 选择、Rust 工具链版本、库类型及构建目录。

Copyright 2022 Matej Knopp。[组件许可文件](packages/ubaa_bindings/cargokit/LICENSE)包含 MIT 全文及 Apache-2.0 许可告知。[Apache-2.0 全文](packages/connectivity_plus_ohos/LICENSE-OHOS)已随仓库提供。单独分发本工具时，请随附所适用的许可正文和声明。

### HarmonyOS 原生插件

下列三个目录保留了上游代码。其他通过 Git 获取的插件见 [OHOS 宿主清单](apps/ubaa_ohos/pubspec.yaml)与[锁文件](apps/ubaa_ohos/pubspec.lock)。请以各文件的版权头和相应许可为准。

- [connectivity_plus_ohos](packages/connectivity_plus_ohos/UPSTREAM.json) 和 [package_info_plus_ohos](packages/package_info_plus_ohos/UPSTREAM.json) 取自 [CPF-Flutter/flutter_plus_plugins](https://gitcode.com/CPF-Flutter/flutter_plus_plugins) 提交 `9571de239933ab2893dbd49037e128135b050a7c` 下两个插件的 OHOS 实现。前者调整了网络状态列表、错误传递和订阅生命周期，后者适配包信息查询通道。两者均调整了 Flutter HAR 引用和日志处理。
  - 原插件声明为 Copyright 2017 The Chromium Authors. All rights reserved. 分别见 [connectivity_plus 的 BSD-3-Clause](packages/connectivity_plus_ohos/LICENSE) 和 [package_info_plus 的 BSD-3-Clause](packages/package_info_plus_ohos/LICENSE)。
  - OHOS 文件署名包括 Hunan OpenValley Digital Industry Development Co., Ltd.（2023、2024，按文件标注）。分别见 [connectivity_plus 的 Apache-2.0](packages/connectivity_plus_ohos/LICENSE-OHOS) 和 [package_info_plus 的 Apache-2.0](packages/package_info_plus_ohos/LICENSE-OHOS)。
- [flutter_secure_storage_ohos](packages/flutter_secure_storage_ohos/README.md) 的插件结构和密钥存储实现源自 [Csy_Gitee/flutter_secure_storage](https://gitee.com/Csy_Gitee/flutter_secure_storage) 提交 `f1a8ada0a000f3c3d0e2ad51eed3b86b57969652`，字符编码和数组工具参考 [CPF-Flutter/fluttertpc_flutter_secure_storage](https://gitcode.com/CPF-Flutter/fluttertpc_flutter_secure_storage) 提交 `67c7b82e85b08a649dfd4f2bb0c455011a9384fa`。本地调整了存储格式、密钥初始化、并发处理、错误返回和日志。[文件清单](packages/flutter_secure_storage_ohos/UPSTREAM.json)记录 Csy_Gitee 基准提交中对应文件的原始 SHA-256。
  - 原插件声明为 Copyright 2017 German Saprykin，保留全部权利。见 [BSD-3-Clause 全文](packages/flutter_secure_storage_ohos/LICENSE-BSD)。
  - OHOS 文件署名包括 Hunan OpenValley Digital Industry Development Co., Ltd.（2023）和 Huawei Device Co., Ltd.（2024）。见 [Apache-2.0 全文](packages/flutter_secure_storage_ohos/LICENSE)。

## 模型、图片与证书

### 本地识别模型

启用 `ubaa_core` 的 `ocr` 功能时，程序嵌入 [common.onnx.gz 和 charset.json](crates/ubaa_core/assets/captcha/)。来源为 [sml2h3/ddddocr](https://github.com/sml2h3/ddddocr) 发布的 [PyPI 1.6.1 软件包](https://pypi.org/project/ddddocr/1.6.1/#files)中的 `common_old.onnx` 和对应字符集。原模型文件的 SHA-256 为 `b8f2ad9cbc1f2e3922a6cb9459e30824e7e2467f3fb4fd61420640e34ea0bf68`。

[转换脚本](scripts/build/convert_captcha_model.py)使用 `ddddocr==1.6.1` 与 `onnx==1.23.2`，将 Microsoft `DynamicQuantizeLSTM` 的权重按比例和零点还原并转置为标准 ONNX `LSTM` 布局，调整输出形状元数据，移除未使用的初始化数据，再压缩模型并导出字符集。推理依赖 `tract-onnx`，其许可另行适用。

软件包的 [MIT 许可文件](docs/licenses/ddddocr-MIT.txt)原署名为 `Copyright © 2022 <copyright holders>`，照录原文。该占位符未指明具体权利人。该版本的 wheel 安装包中未见单列的权重和字符集许可。分发转换版前，应核实该许可对模型及字符集的覆盖范围和署名要求，不据此推定对训练数据享有权利。

### 图片与标识

[应用资源清单](packages/ubaa_app/pubspec.yaml)列有以下图片。仓库历史可说明文件的流转和改动，无法单凭这些记录确认所有原始素材的权利归属及再分发范围。

| 材料 | 可核对的来源与改动 | 仍需核实的事项 |
| --- | --- | --- |
| [图书馆分区座位图](packages/ubaa_app/assets/libbook_maps/) | 29 张分区图从 [UBAA v1 的 drawable 目录](https://github.com/BUAASubnet/UBAA/tree/1f4b8f8412272b6a423d4ad92b396e3db721e6f3/composeApp/src/commonMain/composeResources/drawable)迁移，后转为 WebP。旧版 JPEG 含作者元数据，当前 WebP 未保留相应字段 | 核实原图许可、转码和再分发依据及应保留的署名。元数据本身不足以认定权利人 |
| [健康云插图](packages/ubaa_app/assets/health_cloud/) | 沿用 UBAA 2 的 `kangaroo.webp`、`events.webp`、`measure.webp`，用于体测界面的交互形象与分类图标 | 未见单独的原作者、授权范围及署名说明，需核实图片来源和使用依据 |
| [应用图标](packages/ubaa_app/assets/icons/)及各平台图标 | Premium 替换了应用内图标并新增 Android 黑金启动图标。仓库仍保留普通版的部分平台资源 | 区分不同版本和用途，核实涉及的美术素材、字体及标识的许可 |

公开分发前，若不能确认相应使用依据，应取得授权、替换或移除有关素材。核对范围包括源码包、安装包，以及[文档站](docs/site/public/)和[商店宣传材料](docs/site/store_assets/)中实际使用的图片及标识。

### TLS 根证书

[Flutter 宿主](apps/ubaa_flutter/pubspec.yaml)随包提供 [cacert.pem](apps/ubaa_flutter/assets/tls/cacert.pem)，供 libmpv 校验 HTTPS 媒体连接。该文件与 [certifi 2026.11.20 的同名文件](https://github.com/certifi/python-certifi/blob/2026.11.20/certifi/cacert.pem)一致，来源为 Mozilla NSS 根证书数据，SHA-256 为 `bb92c6ac31c92f4f553bffd6bf093db02c858c23e111b0b4df9bafa3fdbe00d1`。

该文件适用 Mozilla Public License 2.0。请保留 [certifi 随附的许可告知](docs/licenses/certifi-MPL-2.0.txt)并提供 [MPL-2.0 全文](docs/licenses/MPL-2.0.txt)。本仓库所列 PEM 文件即所用版本，可直接取得。若修改后分发，应按 MPL 第 3 条保留声明、提供相应源码形式并告知取得方式。

## 行为准则

[行为准则](CODE_OF_CONDUCT.md)改编自 [Contributor Covenant 2.1 简体中文版](https://github.com/EthicalSource/contributor_covenant/blob/c5c4f2fdd47088cf0979f3553b50938955f5106f/content/version/2/1/code_of_conduct.zh-cn.md)，依 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.zh-hans) 使用。项目补充了报告渠道并修正个别文字，原出处与修改说明保留在文末。

## 分发时如何保留声明

1. **源码和独立组件。** 复制或分发 MIT 软件副本或其实质部分时，一并保留版权及许可声明。分发 BSD 源码时保留版权声明、条件和免责声明，分发二进制时在随附文档或其他材料中重现上述内容。按 Apache-2.0 分发时须附许可全文，在已修改文件中显著标明修改，保留适用的原声明，并按第 4 条传递上游 `NOTICE` 中适用的署名。本文件的汇总说明不能替代文件内应有的标注。
2. **安装包和下载页。** 逐个版本、平台和架构核对实际分发内容。将适用的许可正文、版权、免责声明及必要的署名材料放入安装包或依相应许可随附交付，确保接收者可读。按 AGPL 第 6 条第 d 项提供二进制下载时，须在同一下载处提供无额外费用的对应源码获取途径。源码另行托管时，在二进制下载入口旁明确标明获取位置，并保持可用。对修改后支持远程网络交互的程序，另依第 13 条向所有通过网络与其交互的用户显著提供免费取得该版本对应源码的途径。
3. **依赖和原生库。** [Cargo.lock](Cargo.lock)、[pubspec.lock](pubspec.lock)、各宿主及服务的锁文件和[发布依赖报告](scripts/release/dependency_report.py)用于定位版本和已有材料，不能代替逐项履行许可义务。例如，Android 依赖 `media_kit_libs_android_video 1.3.8` 的构建脚本还会获取 [libmpv Android v1.1.7](https://github.com/media-kit/libmpv-android-video-build/releases/tag/v1.1.7) 的 `default` 构件。该构件的 [mpv 构建脚本](https://github.com/media-kit/libmpv-android-video-build/blob/v1.1.7/buildscripts/scripts/mpv.sh)和 [FFmpeg 配置](https://github.com/media-kit/libmpv-android-video-build/blob/v1.1.7/buildscripts/flavors/default.sh)均禁用了 GPL 选项。仍须按实际打包的原生库核对[许可条件](https://www.ffmpeg.org/legal.html)、源码提供及重新链接等适用要求。Flutter 引擎、字体、扫码组件及其模型、其他平台 SDK 和随站点或服务交付的依赖同样按实际分发范围核对。
