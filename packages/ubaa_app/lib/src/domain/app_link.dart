/// 应用公开外链，不携带账号或学校业务参数。
enum AppLink {
  project('开源项目（GitHub）', 'https://github.com/BUAASubnet/UBAA'),
  feedback('反馈建议（Issues）', 'https://github.com/BUAASubnet/UBAA/issues'),
  userGroup('加入用户群', 'https://qm.qq.com/q/CrGh68jCvY'),
  premiumProject('开源项目（GitHub）', 'https://github.com/StuHelper/UBAA-Premium');

  const AppLink(this.label, this.url);
  final String label;
  final String url;

  static const List<AppLink> aboutLinks = [premiumProject, feedback];
}
