import 'package:ubaa_bindings/ubaa_bindings.dart'
    show CampusCardPayCode, CampusCardPayment, CampusCardTrades;

export 'package:ubaa_bindings/ubaa_bindings.dart'
    show
        CampusCardPayCode,
        CampusCardPayment,
        CampusCardTrade,
        CampusCardTrades;

abstract interface class CampusCardService {
  Future<CampusCardPayCode> payCode();
  Future<CampusCardTrades> trades({required int days, required int page});
  Future<int> balance();
  Future<List<String>> wallets();
  Future<CampusCardPayment> recharge(int cents, String wallet);
}

enum CampusCardVerification { settings, recharge, payCode }

typedef CampusCardVerifier =
    Future<bool> Function(CampusCardVerification purpose);

final class CampusCardSettings {
  const CampusCardSettings({
    required this.wallet,
    required this.thresholdCents,
    required this.rechargeCents,
    bool? biometric,
    this.skipQuickBiometric = false,
    this.skipPayCodeBiometric = false,
    this.hideBalance = false,
  }) : _biometric = biometric;

  static const defaults = CampusCardSettings(
    wallet: null,
    thresholdCents: 0,
    rechargeCents: 5000,
  );

  final String? wallet;
  final int thresholdCents, rechargeCents;
  final bool skipQuickBiometric;
  // 总开关打开时默认保护付款码，只有明确选择才跳过。
  final bool skipPayCodeBiometric;
  bool get verifyPayCode => biometric && !skipPayCodeBiometric;
  final bool hideBalance;

  // 未选择与明确关闭都不验证。只有前者需要首次引导。
  final bool? _biometric;
  bool get biometric => _biometric == true;
  bool get hasBiometricChoice => _biometric != null;

  bool promptsFor(int? balanceCents) =>
      wallet != null && balanceCents != null && balanceCents < thresholdCents;

  bool requiresVerification({required bool quick}) =>
      biometric && !(quick && skipQuickBiometric);

  CampusCardSettings copyWith({
    String? wallet,
    int? thresholdCents,
    int? rechargeCents,
    bool? biometric,
    bool? skipQuickBiometric,
    bool? skipPayCodeBiometric,
    bool? hideBalance,
  }) => CampusCardSettings(
    wallet: wallet ?? this.wallet,
    thresholdCents: thresholdCents ?? this.thresholdCents,
    rechargeCents: rechargeCents ?? this.rechargeCents,
    biometric: biometric ?? _biometric,
    hideBalance: hideBalance ?? this.hideBalance,
    skipPayCodeBiometric:
        (biometric ?? this.biometric) &&
        (skipPayCodeBiometric ?? this.skipPayCodeBiometric),
    skipQuickBiometric:
        (thresholdCents ?? this.thresholdCents) > 0 &&
        (skipQuickBiometric ?? this.skipQuickBiometric),
  );

  static CampusCardSettings decode(Object? value) {
    if (value
        case {
          'wallet': final String? wallet,
          'threshold': final int threshold,
          'recharge': final int recharge,
          'biometric': final bool? biometric,
          'skipQuickBiometric': final bool skip,
          'skipPayCodeBiometric': final bool skipCode,
          'hideBalance': final bool hideBalance,
        }
        when (wallet == null ? threshold == 0 : wallet.isNotEmpty) &&
            threshold >= 0 &&
            threshold <= 0xffffffff &&
            recharge > 0 &&
            recharge <= 0xffffffff &&
            (!skip || threshold > 0) &&
            (!skipCode || biometric == true)) {
      return CampusCardSettings(
        wallet: wallet,
        thresholdCents: threshold,
        rechargeCents: recharge,
        biometric: biometric,
        skipQuickBiometric: skip,
        skipPayCodeBiometric: skipCode,
        hideBalance: hideBalance,
      );
    }
    throw const FormatException('校园卡设置无效');
  }

  Map<String, Object?> encode() => {
    'wallet': wallet,
    'threshold': thresholdCents,
    'recharge': rechargeCents,
    'biometric': _biometric,
    'skipQuickBiometric': skipQuickBiometric,
    'hideBalance': hideBalance,
    'skipPayCodeBiometric': skipPayCodeBiometric,
  };
}

int? campusCardCents(String input) {
  final match = RegExp(
    r'^([0-9]{1,8})(?:\.([0-9]{1,2}))?$',
  ).firstMatch(input.trim());
  if (match == null) return null;
  final cents =
      int.parse(match[1]!) * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
  return cents <= 0xffffffff ? cents : null;
}

String campusCardYuan(int cents) =>
    '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

String campusCardWalletName(String code) => switch (code) {
  'icbc' => '中国工商银行钱包',
  'abc' => '中国农业银行钱包',
  'boc' => '中国银行钱包',
  'ccb' => '中国建设银行钱包',
  'psbc' => '中国邮政储蓄银行钱包',
  'comm' => '交通银行钱包',
  'mybank' => '网商银行钱包',
  'cmb' => '招商银行钱包',
  'webank' => '微众银行钱包',
  _ => '数币钱包（$code）',
};
