import 'package:ubaa_app/domain.dart';

import 'infrastructure/preferences.dart';

/// 沿用 Premium 2.3 的按账号偏好键，只保存银行代码、阈值和快捷金额。
final class CampusCardSettingsStore
    implements AccountScopedStore, AccountPreferenceMigration {
  CampusCardSettingsStore({
    required String scope,
    required PreferenceValues values,
  }) : _store = AccountPreferences(
         scope: scope,
         kind: 'campus-card',
         values: values,
         decode: CampusCardSettings.decode,
         encode: (settings) => settings.encode(),
       );

  final AccountPreferences<CampusCardSettings> _store;

  Future<CampusCardSettings?> read(String account) => _store.read(account);

  Future<void> write(String account, CampusCardSettings settings) =>
      _store.replace(account, settings);

  @override
  Future<void> clearAccount(String account) => _store.clear(account);

  @override
  Future<bool> migrateAccount(String previous, String current) =>
      _store.migrateAccount(previous, current);
}
