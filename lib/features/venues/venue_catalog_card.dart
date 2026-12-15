import 'package:flutter/material.dart';

import '../../design/celebration_theme.dart';
import 'data/venue_catalog_repository.dart';
import 'venue_format.dart';

// Temporary covers only for the fictional venues in supabase/seed.sql.
const _covers = {
  '2668b5e3-8c2b-43be-9b7c-83b745123001': 'assets/demo_venues/39394236.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123002': 'assets/demo_venues/19986483.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123003': 'assets/demo_venues/35237595.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123004': 'assets/demo_venues/37296136.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123005': 'assets/demo_venues/18823961.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123006': 'assets/demo_venues/36845221.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123007': 'assets/demo_venues/14457438.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123008': 'assets/demo_venues/30151919.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123009': 'assets/demo_venues/12519444.jpg',
  '2668b5e3-8c2b-43be-9b7c-83b745123010': 'assets/demo_venues/36502347.jpg',
};

class VenueCover extends StatelessWidget {
  const VenueCover(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    const placeholder = ColoredBox(
      color: CelebrationTheme.peach,
      child: Center(
        child: Icon(
          Icons.celebration_outlined,
          size: 42,
          color: CelebrationTheme.berry,
        ),
      ),
    );
    final asset = _covers[id];
    if (asset == null) return placeholder;
    return Image.asset(
      asset,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      semanticLabel: 'Temsili mekân fotoğrafı',
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}

class VenueCatalogCard extends StatelessWidget {
  const VenueCatalogCard({
    super.key,
    required this.venue,
    required this.dated,
    required this.services,
    required this.onTap,
  });

  final VenueSummary venue;
  final bool dated;
  final Set<VenueSearchService> services;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final alternative = venue.missingServices.isNotEmpty;
    final type = Theme.of(context).textTheme;
    final available = services.difference(venue.missingServices.toSet());
    final review = formatVenueReviewSummary(
      context,
      venue.ratingAverage,
      venue.reviewCount,
    );
    final price = venue.previewTotalKurus ?? venue.sectionPriceKurus;
    final section = venue.sectionName;
    final priceLabel = venue.previewTotalKurus != null
        ? 'Tahmini toplam'
        : section == null
        ? 'Bölüm ücreti'
        : '$section · Bölüm ücreti';
    final title = Theme.of(context).textTheme.titleMedium;
    return Card(
      margin: const EdgeInsets.fromLTRB(17, 0, 17, 16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!alternative)
              Stack(
                alignment: Alignment.bottomLeft,
                children: [
                  Positioned.fill(child: VenueCover(venue.id)),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            const Color(0x33261014),
                            const Color(0xED261014),
                          ],
                          stops: const [0, .47, 1],
                        ),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 186),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (services.isNotEmpty)
                            const DecoratedBox(
                              decoration: ShapeDecoration(
                                color: CelebrationTheme.cream,
                                shape: StadiumBorder(),
                              ),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 6,
                                ),
                                child: _IconText(
                                  Icons.check_rounded,
                                  'Tam eşleşme',
                                  color: CelebrationTheme.sage,
                                ),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                          const SizedBox(height: 36),
                          Text(
                            venue.name,
                            style: CelebrationTheme.heading.copyWith(
                              fontSize: 25,
                              color: Colors.white,
                              letterSpacing: -.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 13, 15, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (alternative)
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: SizedBox(
                            width: 75,
                            height: 78,
                            child: VenueCover(venue.id),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                venue.name,
                                style: CelebrationTheme.heading.copyWith(
                                  fontSize: 21,
                                  letterSpacing: -.6,
                                ),
                              ),
                              const SizedBox(height: 6),
                              _IconText(
                                Icons.info_outline,
                                'Eksik hizmetler ${venue.missingServices.map((s) => s.label).join(', ')}',
                                color: CelebrationTheme.amber,
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  else if (!dated)
                    Text(venue.description, style: type.bodyMedium),
                  if (available.isNotEmpty) ...[
                    if (alternative) const SizedBox(height: 10),
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        for (final service in available)
                          _IconText(
                            switch (service) {
                              VenueSearchService.food =>
                                Icons.restaurant_rounded,
                              VenueSearchService.decoration =>
                                Icons.auto_awesome_outlined,
                              VenueSearchService.photography =>
                                Icons.camera_alt_outlined,
                            },
                            service.label,
                            color: CelebrationTheme.berry,
                          ),
                      ],
                    ),
                  ],
                  if (venue.startHour case final hour?) ...[
                    if (services.isNotEmpty) const SizedBox(height: 8),
                    _IconText(
                      Icons.schedule,
                      'Başlangıç ${hour.toString().padLeft(2, '0')}:00',
                    ),
                  ],
                  if (dated) ...[
                    const SizedBox(height: 7),
                    _IconText(Icons.star_border_rounded, review),
                    const Divider(height: 22),
                  ],
                  if (!dated) const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: !dated
                            ? _IconText(Icons.star_border_rounded, review)
                            : price == null
                            ? const Text('Bölüm ücreti henüz tanımlanmadı.')
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(priceLabel, style: type.bodySmall),
                                  Text(
                                    formatVenuePrice(context, price),
                                    style: title?.copyWith(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -.4,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                      if (onTap != null) ...[
                        const SizedBox(width: 8),
                        if (MediaQuery.textScalerOf(context).scale(14) > 18 ||
                            alternative)
                          const Icon(
                            Icons.arrow_forward_rounded,
                            color: CelebrationTheme.berry,
                          )
                        else
                          const DecoratedBox(
                            decoration: ShapeDecoration(
                              shape: StadiumBorder(),
                              color: CelebrationTheme.berry,
                            ),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    'İncele',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 17,
                                    color: Colors.white,
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IconText extends StatelessWidget {
  const _IconText(this.icon, this.label, {this.color = CelebrationTheme.muted});
  final IconData icon;
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 17, color: color),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: color,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    ],
  );
}
