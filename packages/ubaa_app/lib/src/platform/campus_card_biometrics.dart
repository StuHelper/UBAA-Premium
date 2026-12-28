import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:ubaa_app/domain.dart';

bool get supportsCampusCardBiometrics =>
    defaultTargetPlatform == TargetPlatform.android &&
    Platform.operatingSystem != 'ohos';

const _channel = MethodChannel('cn.edu.ubaa/campus-card-biometrics');

/// 仅用于判断是否展示引导。付款仍需当场验证。
Future<bool> campusCardBiometricsAvailable() async {
  if (!supportsCampusCardBiometrics) return false;
  try {
    return await _channel.invokeMethod<bool>('isAvailable') == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// 取消是正常操作。平台异常只返回固定提示，不把系统异常或设备详情写入诊断。
Future<bool> verifyCampusCardBiometrics(CampusCardVerification purpose) async {
  String? status;
  try {
    status = await _channel.invokeMethod<String>(switch (purpose) {
      CampusCardVerification.settings => 'verifySettings',
      CampusCardVerification.recharge => 'verifyPayment',
      CampusCardVerification.payCode => 'verifyPayCode',
    });
  } on MissingPluginException {
    status = 'unsupported';
  } on PlatformException {
    status = 'unavailable';
  }
  if (status == 'verified') return true;
  if (status == 'cancelled') return false;
  throw UiError(
    code: UbaaErrorCode.businessUnavailable,
    title: '生物验证未通过',
    message: switch (status) {
      'unsupported' => '此设备不支持校园卡生物验证。',
      'notEnrolled' => '请先在系统设置中录入可用于付款的指纹或人脸。',
      'locked' => '生物验证已锁定，请稍后再试。',
      _ => '生物验证暂不可用，请检查系统设置后再试。',
    },
  );
}
