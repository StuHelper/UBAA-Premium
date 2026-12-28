import 'package:ubaa_app/domain.dart';

import 'infrastructure/preferences.dart';

/// 支付设置仅按当前账号保存验证策略和展示偏好，不保存生物信息。
final class CampusCardSettingsStore implements AccountScopedStore {
  CampusCardSettingsStore({
    required String scope,
    required PreferenceValues values,
  }) : _store = AccountPreferences(
         scope: scope,
         kind: 'campus-card',
         values: values,
         decode: CampusCardSettings.decode,
         encode: (settings) => settings.encode(),
       ),
       review = CampusCardReviewStore(scope: scope, values: values);

  final AccountPreferences<CampusCardSettings> _store;
  final CampusCardReviewStore review;

  Future<CampusCardSettings?> read(String account) => _store.read(account);

  Future<void> write(String account, CampusCardSettings settings) =>
      _store.replace(account, settings);

  @override
  Future<void> clearAccount(String account) => _store.clear(account);
}

/// 独立于快捷设置，付款前仅写入 true。明确核对时允许移除损坏的标记。
final class CampusCardReviewStore implements AccountScopedStore {
  CampusCardReviewStore({
    required String scope,
    required PreferenceValues values,
  }) : _store = AccountPreferences(
         scope: scope,
         kind: 'campus-card-review',
         values: values,
         decode: (value) =>
             value == true ? true : throw const FormatException('校园卡核对状态无效'),
         encode: (pending) => pending,
       );

  final AccountPreferences<bool> _store;

  Future<bool> pending(String account) async =>
      await _store.read(account) ?? false;

  Future<void> begin(String account) => _store.update(account, (pending) {
    if (pending == true) {
      throw const UiError(
        code: UbaaErrorCode.outcomeUnknown,
        title: '请先核对充值结果',
        message: '上一笔充值仍待核对',
      );
    }
    return true;
  });

  @override
  Future<void> clearAccount(String account) => _store.clear(account);
}
