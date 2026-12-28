import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ubaa_app/domain.dart';

import '../../common/chip_strip.dart';
import '../../common/error_card.dart';
import '../../common/state_panel.dart';
import '../../shared/loading.dart';
import '../../shared/refresh.dart';
import '../../shared/text.dart';
import '../../theme.dart';
import 'home.dart';

class CampusCardTradesPane extends StatefulWidget {
  const CampusCardTradesPane({super.key, required this.card});

  final CampusCardHome card;

  @override
  State<CampusCardTradesPane> createState() => _CampusCardTradesPaneState();
}

class _CampusCardTradesPaneState extends State<CampusCardTradesPane> {
  final _items = <CampusCardTrade>[];
  int _days = 7;
  int _page = 0;
  DateTime? _loadedDay;
  int _revision = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _appending = false;
  UiError? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({int? days, bool append = false}) async {
    final switching = days != null && days != _days;
    if ((_loading && !switching) || (append && !_hasMore)) return;
    final revision = ++_revision;
    final generation = widget.card.generation.value;
    bool current() =>
        mounted &&
        revision == _revision &&
        generation == widget.card.generation.value;
    final today = homeCampusTime(widget.card.now());
    // Core 按北京时间的当天计算查询范围，跨日后续页只能从第一页重新读取。
    final continuing = append && DateUtils.isSameDay(_loadedDay, today);
    final page = continuing ? _page + 1 : 1;
    setState(() {
      if (switching) {
        _days = days;
        _items.clear();
        _hasMore = false;
      }
      _loading = true;
      _appending = continuing;
      _error = null;
    });
    try {
      final trades = await widget.card.service!.trades(days: _days, page: page);
      if (!current()) return;
      if (continuing &&
          !DateUtils.isSameDay(today, homeCampusTime(widget.card.now()))) {
        _loading = false;
        await _load();
        return;
      }
      if (!continuing) _items.clear();
      // 上游没有流水 ID，相同时间、金额和商户也可能是不同交易。
      _items.addAll(trades.items);
      _page = page;
      _loadedDay = today;
      _hasMore = trades.hasMore;
    } on Object catch (error) {
      if (!current()) return;
      _error = error is UiError
          ? error
          : const UiError(
              code: UbaaErrorCode.internalError,
              title: '流水查询失败',
              message: '暂时无法读取校园卡交易流水。',
            );
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: UbaaTheme.pageInsets(context, top: 4, bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: UiChipStrip(
                  children: [
                    for (final days in const [7, 30, 90])
                      ChoiceChip(
                        label: Text('近 $days 天'),
                        selected: _days == days,
                        onSelected: (selected) {
                          if (selected) unawaited(_load(days: days));
                        },
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新流水',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
        if (_items.isNotEmpty && !_appending && (_loading || _error != null))
          Padding(
            padding: UbaaTheme.pageInsets(context, top: 0, bottom: 8),
            child: _loading
                ? const LoadingPlaceholder(compact: true)
                : UiInlineRetry(
                    message: '刷新失败，已保留原流水',
                    error: _error,
                    onRetry: _load,
                  ),
          ),
        Expanded(
          child: PullToRefresh(
            enabled: !_loading,
            onRefresh: _load,
            child: _list(context),
          ),
        ),
      ],
    );
  }

  Widget _list(BuildContext context) {
    final error = _error;
    if (_items.isEmpty) {
      if (_loading) return const RefreshViewport(child: LoadingPlaceholder());
      if (error != null) {
        return ListView(
          padding: UbaaTheme.pageInsets(context, top: 4),
          children: [
            FriendlyErrorCard(
              error: error,
              allowManualRetry: true,
              onRetry: _load,
            ),
          ],
        );
      }
      return RefreshViewport(
        child: UiStatePanel(
          icon: Icons.receipt_long_outlined,
          title: '近 $_days 天暂无交易流水',
        ),
      );
    }
    return ListView.builder(
      key: ValueKey(_days),
      padding: UbaaTheme.pageInsets(context, top: 0, bottom: 32),
      itemCount: _items.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index < _items.length) {
          return DecoratedBox(
            decoration: UbaaTheme.groupedRowDecoration(
              Theme.of(context).colorScheme,
              first: index == 0,
              last: index == _items.length - 1,
            ),
            child: _TradeRow(_items[index]),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _appending && error != null
              ? UiInlineRetry(
                  message: '加载更多流水失败',
                  error: error,
                  onRetry: () => _load(append: true),
                )
              : TextButton(
                  onPressed: _loading ? null : () => _load(append: true),
                  child: Text(_loading && _appending ? '加载中…' : '加载更多'),
                ),
        );
      },
    );
  }
}

class _TradeRow extends StatelessWidget {
  const _TradeRow(this.trade);
  final CampusCardTrade trade;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final merchant = uiNonBlank(trade.merchant);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  merchant ?? trade.kind,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  uiFormatYuanCents(trade.amountCents),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 2,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 2,
                children: [
                  if (merchant != null) Text(trade.kind, style: secondary),
                  Text(trade.date, style: secondary),
                ],
              ),
              Text(
                '余额 ${uiFormatYuanCents(trade.balanceCents)}',
                style: secondary,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
