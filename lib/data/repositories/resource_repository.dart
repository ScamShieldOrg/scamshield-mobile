import '../models/resource_entry.dart';
import '../services/resource_service.dart';

class ResourceRepository {
  const ResourceRepository();

  static const _service = ResourceService();

  Future<List<String>> loadPublicEvidence(int id) =>
      _service.fetchPublicEvidence(id);

  Future<ResourceEntry?> findPhoneWarning(String phone) async {
    final normalized = _phoneKey(phone);
    if (normalized.isEmpty) return null;
    final keyword = normalized.startsWith('0')
        ? normalized.substring(1)
        : normalized;
    for (var page = 0; ; page++) {
      final result = await load(
        list: ResourceList.warnings,
        type: ResourceType.phone,
        keyword: keyword,
        page: page,
      );
      for (final entry in result.entries) {
        if (entry.type?.toUpperCase() == 'PHONE' &&
            _phoneKey(entry.title) == normalized) {
          return entry;
        }
      }
      if (!result.hasNext || result.entries.isEmpty) return null;
    }
  }

  static String _phoneKey(String value) {
    final compact = value.trim().replaceAll(RegExp(r'[\s().-]'), '');
    return compact.replaceFirst(RegExp(r'^(?:\+84|84)(?=\d{9,10}$)'), '0');
  }

  Future<ResourcePage> load({
    required ResourceList list,
    int page = 0,
    String keyword = '',
    ResourceType type = ResourceType.all,
    ResourceSort sort = ResourceSort.newest,
  }) async {
    final query = keyword.trim();
    final data = await _service.fetch(list.path, {
      'page': '$page',
      'size': '10',
      if (query.isNotEmpty) 'keyword': query,
      if (list == ResourceList.warnings && type.code != null)
        'resourceType': type.code!,
      if (list == ResourceList.verified) 'sortBy': sort.name,
    });
    final entries = (data['data'] as List<dynamic>)
        .map(
          (item) => ResourceEntry.fromJson(item as Map<String, dynamic>, list),
        )
        .toList();
    // The warning endpoint has no sort parameter. The web sorts each page.
    if (list == ResourceList.warnings) {
      switch (sort) {
        case ResourceSort.newest:
          break;
        case ResourceSort.name:
          entries.sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          );
        case ResourceSort.reports:
          entries.sort((a, b) => b.warnings.compareTo(a.warnings));
      }
    }
    return (
      entries: entries,
      total: (data['totalItems'] as num).toInt(),
      hasNext: data['hasNext'] == true,
    );
  }
}
