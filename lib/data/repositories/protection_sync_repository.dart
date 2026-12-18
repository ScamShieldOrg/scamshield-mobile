import '../services/protection_sync_service.dart';

class ProtectionSyncRepository {
  const ProtectionSyncRepository([
    this.service = const ProtectionSyncService(),
  ]);
  final ProtectionSyncService service;
  Future<Set<String>> options(String owner) async =>
      (await service.local('options', {'owner': owner}) as List)
          .cast<String>()
          .toSet();
  Future<int> historyDays(String owner) async =>
      await service.local('historyTtlDays', {'owner': owner}) as int;

  Future<void> configure(
    String owner,
    Set<String> groups,
    int? historyDays,
  ) async {
    await service.local('configure', {
      'owner': owner,
      'groups': groups.toList(),
      if (historyDays != null) 'historyTtlDays': historyDays,
    });
  }

  Future<void> sync(
    String owner,
    Set<String> groups,
    bool Function() active,
    Future<String> Function(bool) token,
  ) async {
    var failed = false;
    for (final group in [
      'TTL',
      'SETTINGS',
      'BLOCK',
      'WATCH',
      'CALL',
      'MESSAGE',
    ]) {
      if (!groups.contains(group)) continue;
      final args = {'owner': owner, 'group': group};
      try {
        while (active()) {
          final cursor = await service.local('cursor', args) as int;
          if (!active()) return;
          final page = await service.exchange(group, cursor, [], token);
          if (!active()) return;
          final next = page['cursor'] as int;
          if (next < cursor || (next == cursor && page['hasMore'] == true)) {
            throw StateError('Invalid cursor');
          }
          await service.local('apply', {
            ...args,
            'items': page['items'],
            'cursor': next,
            'serverTime': page['serverTime'],
          });
          if (page['hasMore'] != true) break;
        }
        while (active()) {
          final batch = await service.local('pending', args) as List;
          if (batch.isEmpty) break;
          if (!active()) return;
          final ack = await service.exchange(group, 0, batch, token);
          if (!active()) return;
          if ((ack['items'] as List).length != batch.length) {
            throw StateError('Incomplete response');
          }
          await service.local('apply', {
            ...args,
            'items': ack['items'],
            'serverTime': ack['serverTime'],
            'sent': [for (final row in batch) row['operationId']],
          });
        }
      } catch (_) {
        if (!active()) return;
        if (group == 'TTL') rethrow;
        failed = true;
      }
    }
    if (failed) throw StateError('Incomplete sync');
  }
}
