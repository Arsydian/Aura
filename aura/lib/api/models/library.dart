// Library model: a top-level collection on an ABS server, holding either
// books or podcasts (`mediaType` decides which).
class AbsLibrary {
  const AbsLibrary({
    required this.id,
    required this.name,
    required this.mediaType,
    this.icon = 'database',
    this.displayOrder = 0,
  });

  factory AbsLibrary.fromJson(Map<String, dynamic> json) => AbsLibrary(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Library',
        mediaType: json['mediaType'] as String? ?? 'book',
        icon: json['icon'] as String? ?? 'database',
        displayOrder: (json['displayOrder'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String name;

  /// 'book' or 'podcast'.
  final String mediaType;

  /// ABS icon name (decorative only; we map a few to Material icons).
  final String icon;

  final int displayOrder;

  bool get isPodcast => mediaType == 'podcast';
}
