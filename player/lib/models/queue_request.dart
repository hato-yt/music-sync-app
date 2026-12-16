class QueueRequest {
  const QueueRequest({
    required this.requestId,
    required this.type,
    required this.sourceUrl,
    required this.targetId,
    required this.requestedBy,
    required this.requestedAt,
    required this.status,
    required this.processedBy,
    required this.processedAt,
    required this.error,
    required this.retryCount,
    this.extra = const {},
  });

  final String requestId;
  final String type;
  final String sourceUrl;
  final String? targetId;
  final String requestedBy;
  final String requestedAt;
  final String status;
  final String? processedBy;
  final String? processedAt;
  final String? error;
  final int retryCount;
  final Map<String, dynamic> extra;

  factory QueueRequest.fromJson(Map<String, dynamic> json) {
    return QueueRequest(
      requestId: (json['request_id'] ?? '').toString(),
      type: (json['type'] ?? '').toString(),
      sourceUrl: (json['source_url'] ?? '').toString(),
      targetId: json['target_id'] as String?,
      requestedBy: (json['requested_by'] ?? '').toString(),
      requestedAt: (json['requested_at'] ?? '').toString(),
      status: (json['status'] ?? '').toString(),
      processedBy: json['processed_by'] as String?,
      processedAt: json['processed_at'] as String?,
      error: json['error'] as String?,
      retryCount: _asInt(json['retry_count']) ?? 0,
      extra: _queueExtra(json),
    );
  }

  static const Set<String> _keys = {
    'request_id',
    'type',
    'source_url',
    'target_id',
    'requested_by',
    'requested_at',
    'status',
    'processed_by',
    'processed_at',
    'error',
    'retry_count',
  };

  Map<String, dynamic> toJson() {
    final data = <String, dynamic>{
      'request_id': requestId,
      'type': type,
      'source_url': sourceUrl,
      'target_id': targetId,
      'requested_by': requestedBy,
      'requested_at': requestedAt,
      'status': status,
      'processed_by': processedBy,
      'processed_at': processedAt,
      'error': error,
      'retry_count': retryCount,
    };
    data.addAll(extra);
    return data;
  }

  QueueRequest copyWith({
    String? status,
    String? processedBy,
    String? processedAt,
    String? error,
    int? retryCount,
  }) {
    return QueueRequest(
      requestId: requestId,
      type: type,
      sourceUrl: sourceUrl,
      targetId: targetId,
      requestedBy: requestedBy,
      requestedAt: requestedAt,
      status: status ?? this.status,
      processedBy: processedBy ?? this.processedBy,
      processedAt: processedAt ?? this.processedAt,
      error: error ?? this.error,
      retryCount: retryCount ?? this.retryCount,
      extra: extra,
    );
  }

  bool get isOpen => status == 'requested' || status == 'processing';
}

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}

Map<String, dynamic> _queueExtra(Map<String, dynamic> json) => {
      for (final entry in json.entries)
        if (!QueueRequest._keys.contains(entry.key)) entry.key: entry.value,
    };
