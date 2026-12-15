enum VenueSearchService {
  food('FOOD_SERVICE', 'Yemek servisi'),
  decoration('DECORATION', 'Süsleme'),
  photography('PHOTOGRAPHY', 'Fotoğraf');

  const VenueSearchService(this.apiValue, this.label);
  final String apiValue;
  final String label;

  static List<VenueSearchService> readMissing(Object? value) {
    if (value == null) return const [];
    if (value is! List) throw const FormatException('Invalid service list');
    return List.unmodifiable(
      value.map(
        (code) => values.singleWhere((service) => service.apiValue == code),
      ),
    );
  }
}
