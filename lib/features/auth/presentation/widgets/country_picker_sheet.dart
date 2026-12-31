import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class CountryInfo {
  final String name;
  final String dialCode;
  final String flag;

  const CountryInfo({
    required this.name,
    required this.dialCode,
    required this.flag,
  });
}

CountryInfo? findCountryByIso(String? isoCode) {
  if (isoCode == null || isoCode.isEmpty) return null;
  final upper = isoCode.toUpperCase().trim();
  const isoMap = {
    'IN': 'India',
    'US': 'United States',
    'GB': 'United Kingdom',
    'UK': 'United Kingdom',
    'CA': 'Canada',
    'AU': 'Australia',
    'AE': 'United Arab Emirates',
    'SG': 'Singapore',
    'DE': 'Germany',
    'FR': 'France',
    'JP': 'Japan',
    'CN': 'China',
    'BR': 'Brazil',
    'RU': 'Russia',
    'SA': 'Saudi Arabia',
    'ZA': 'South Africa',
    'NZ': 'New Zealand',
    'IT': 'Italy',
    'ES': 'Spain',
    'NL': 'Netherlands',
    'SE': 'Sweden',
    'CH': 'Switzerland',
    'IE': 'Ireland',
    'BD': 'Bangladesh',
    'PK': 'Pakistan',
    'LK': 'Sri Lanka',
    'NP': 'Nepal',
    'MY': 'Malaysia',
    'ID': 'Indonesia',
    'PH': 'Philippines',
    'TH': 'Thailand',
    'VN': 'Vietnam',
    'KR': 'South Korea',
    'MX': 'Mexico',
    'EG': 'Egypt',
    'NG': 'Nigeria',
    'KE': 'Kenya',
  };
  final targetName = isoMap[upper];
  if (targetName != null) {
    for (final c in allCountries) {
      if (c.name.toLowerCase() == targetName.toLowerCase()) {
        return c;
      }
    }
  }
  return null;
}

const List<CountryInfo> allCountries = [
  CountryInfo(name: 'Afghanistan', dialCode: '+93', flag: '🇦🇫'),
  CountryInfo(name: 'Åland Islands', dialCode: '+358', flag: '🇦🇽'),
  CountryInfo(name: 'Albania', dialCode: '+355', flag: '🇦🇱'),
  CountryInfo(name: 'Algeria', dialCode: '+213', flag: '🇩🇿'),
  CountryInfo(name: 'American Samoa', dialCode: '+1', flag: '🇦🇸'),
  CountryInfo(name: 'Andorra', dialCode: '+376', flag: '🇦🇩'),
  CountryInfo(name: 'Angola', dialCode: '+244', flag: '🇦🇴'),
  CountryInfo(name: 'Anguilla', dialCode: '+1', flag: '🇦🇮'),
  CountryInfo(name: 'Antarctica', dialCode: '+880', flag: '🇦🇶'),
  CountryInfo(name: 'Antigua & Barbuda', dialCode: '+1', flag: '🇦🇬'),
  CountryInfo(name: 'Argentina', dialCode: '+54', flag: '🇦🇷'),
  CountryInfo(name: 'Armenia', dialCode: '+374', flag: '🇦🇲'),
  CountryInfo(name: 'Aruba', dialCode: '+297', flag: '🇦🇼'),
  CountryInfo(name: 'Australia', dialCode: '+61', flag: '🇦🇺'),
  CountryInfo(name: 'Austria', dialCode: '+43', flag: '🇦🇹'),
  CountryInfo(name: 'Azerbaijan', dialCode: '+994', flag: '🇦🇿'),
  CountryInfo(name: 'Bahamas', dialCode: '+1', flag: '🇧🇸'),
  CountryInfo(name: 'Bahrain', dialCode: '+973', flag: '🇧🇭'),
  CountryInfo(name: 'Bangladesh', dialCode: '+880', flag: '🇧🇩'),
  CountryInfo(name: 'Barbados', dialCode: '+1', flag: '🇧🇧'),
  CountryInfo(name: 'Belgium', dialCode: '+32', flag: '🇧🇪'),
  CountryInfo(name: 'Belize', dialCode: '+501', flag: '🇧🇿'),
  CountryInfo(name: 'Bermuda', dialCode: '+1', flag: '🇧🇲'),
  CountryInfo(name: 'Brazil', dialCode: '+55', flag: '🇧🇷'),
  CountryInfo(name: 'Canada', dialCode: '+1', flag: '🇨🇦'),
  CountryInfo(name: 'Chile', dialCode: '+56', flag: '🇨🇱'),
  CountryInfo(name: 'China', dialCode: '+86', flag: '🇨🇳'),
  CountryInfo(name: 'Colombia', dialCode: '+57', flag: '🇨🇴'),
  CountryInfo(name: 'Costa Rica', dialCode: '+506', flag: '🇨🇷'),
  CountryInfo(name: 'Croatia', dialCode: '+385', flag: '🇭🇷'),
  CountryInfo(name: 'Cyprus', dialCode: '+357', flag: '🇨🇾'),
  CountryInfo(name: 'Czech Republic', dialCode: '+420', flag: '🇨🇿'),
  CountryInfo(name: 'Denmark', dialCode: '+45', flag: '🇩🇰'),
  CountryInfo(name: 'Dominican Republic', dialCode: '+1', flag: '🇩🇴'),
  CountryInfo(name: 'Egypt', dialCode: '+20', flag: '🇪🇬'),
  CountryInfo(name: 'Estonia', dialCode: '+372', flag: '🇪🇪'),
  CountryInfo(name: 'Finland', dialCode: '+358', flag: '🇫🇮'),
  CountryInfo(name: 'France', dialCode: '+33', flag: '🇫🇷'),
  CountryInfo(name: 'Germany', dialCode: '+49', flag: '🇩🇪'),
  CountryInfo(name: 'Greece', dialCode: '+30', flag: '🇬🇷'),
  CountryInfo(name: 'Hong Kong', dialCode: '+852', flag: '🇭🇰'),
  CountryInfo(name: 'Hungary', dialCode: '+36', flag: '🇭🇺'),
  CountryInfo(name: 'Iceland', dialCode: '+354', flag: '🇮🇸'),
  CountryInfo(name: 'India', dialCode: '+91', flag: '🇮🇳'),
  CountryInfo(name: 'Indonesia', dialCode: '+62', flag: '🇮🇩'),
  CountryInfo(name: 'Ireland', dialCode: '+353', flag: '🇮🇪'),
  CountryInfo(name: 'Israel', dialCode: '+972', flag: '🇮🇱'),
  CountryInfo(name: 'Italy', dialCode: '+39', flag: '🇮🇹'),
  CountryInfo(name: 'Jamaica', dialCode: '+1', flag: '🇯🇲'),
  CountryInfo(name: 'Japan', dialCode: '+81', flag: '🇯🇵'),
  CountryInfo(name: 'Kenya', dialCode: '+254', flag: '🇰🇪'),
  CountryInfo(name: 'Kuwait', dialCode: '+965', flag: '🇰🇼'),
  CountryInfo(name: 'Malaysia', dialCode: '+60', flag: '🇲🇾'),
  CountryInfo(name: 'Mexico', dialCode: '+52', flag: '🇲🇽'),
  CountryInfo(name: 'Netherlands', dialCode: '+31', flag: '🇳🇱'),
  CountryInfo(name: 'New Zealand', dialCode: '+64', flag: '🇳🇿'),
  CountryInfo(name: 'Nigeria', dialCode: '+234', flag: '🇳🇬'),
  CountryInfo(name: 'Norway', dialCode: '+47', flag: '🇳🇴'),
  CountryInfo(name: 'Pakistan', dialCode: '+92', flag: '🇵🇰'),
  CountryInfo(name: 'Philippines', dialCode: '+63', flag: '🇵🇭'),
  CountryInfo(name: 'Poland', dialCode: '+48', flag: '🇵🇱'),
  CountryInfo(name: 'Portugal', dialCode: '+351', flag: '🇵🇹'),
  CountryInfo(name: 'Qatar', dialCode: '+974', flag: '🇶🇦'),
  CountryInfo(name: 'Saudi Arabia', dialCode: '+966', flag: '🇸🇦'),
  CountryInfo(name: 'Singapore', dialCode: '+65', flag: '🇸🇬'),
  CountryInfo(name: 'South Africa', dialCode: '+27', flag: '🇿🇦'),
  CountryInfo(name: 'South Korea', dialCode: '+82', flag: '🇰🇷'),
  CountryInfo(name: 'Spain', dialCode: '+34', flag: '🇪🇸'),
  CountryInfo(name: 'Sweden', dialCode: '+46', flag: '🇸🇪'),
  CountryInfo(name: 'Switzerland', dialCode: '+41', flag: '🇨🇭'),
  CountryInfo(name: 'Taiwan', dialCode: '+886', flag: '🇹🇼'),
  CountryInfo(name: 'Thailand', dialCode: '+66', flag: '🇹🇭'),
  CountryInfo(name: 'Turkey', dialCode: '+90', flag: '🇹🇷'),
  CountryInfo(name: 'Ukraine', dialCode: '+380', flag: '🇺🇦'),
  CountryInfo(name: 'United Arab Emirates', dialCode: '+971', flag: '🇦🇪'),
  CountryInfo(name: 'United Kingdom', dialCode: '+44', flag: '🇬🇧'),
  CountryInfo(name: 'United States', dialCode: '+1', flag: '🇺🇸'),
  CountryInfo(name: 'Vietnam', dialCode: '+84', flag: '🇻🇳'),
];

class _DragState {
  final String? letter;
  final double offset;
  const _DragState(this.letter, this.offset);
}

class CountryPickerSheet extends StatefulWidget {
  final List<CountryInfo> countries;
  final CountryInfo selectedCountry;

  const CountryPickerSheet({
    super.key,
    required this.countries,
    required this.selectedCountry,
  });

  @override
  State<CountryPickerSheet> createState() => CountryPickerSheetState();
}

class CountryPickerSheetState extends State<CountryPickerSheet> {
  String _searchQuery = '';
  final _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _letterKeys = {};
  final ValueNotifier<_DragState> _dragState = ValueNotifier(
    const _DragState(null, 0.0),
  );

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    _dragState.dispose();
    super.dispose();
  }

  void _scrollTo(String letter, {bool animate = true}) {
    final key = _letterKeys[letter];
    if (key != null && key.currentContext != null) {
      if (animate) {
        Scrollable.ensureVisible(
          key.currentContext!,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
        );
      } else {
        Scrollable.ensureVisible(key.currentContext!, duration: Duration.zero);
      }
    }
  }

  Widget _buildCountryItem(
    CountryInfo c,
    bool isSelected,
    bool isLast,
    bool isFirst,
  ) {
    return InkWell(
      onTap: () => Navigator.pop(context, c),
      borderRadius: BorderRadius.vertical(
        top: isFirst ? const Radius.circular(16) : Radius.zero,
        bottom: isLast ? const Radius.circular(16) : Radius.zero,
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 13.0,
            ),
            child: Row(
              children: [
                Text(
                  c.flag,
                  style: const TextStyle(fontSize: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    c.name,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                      color: isSelected ? const Color(0xFFF5F5F7) : const Color(0xFFE5E5EA),
                    ),
                  ),
                ),
                Text(
                  c.dialCode,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: isSelected ? Colors.white : const Color(0xFF8E8E93),
                  ),
                ),
                if (isSelected) ...[
                  const SizedBox(width: 8),
                  const Icon(
                    LucideIcons.check,
                    size: 16,
                    color: Colors.white,
                  ),
                ],
              ],
            ),
          ),
          if (!isLast)
            const Divider(
              height: 1,
              indent: 52,
              color: Color(0x14FFFFFF),
            ),
        ],
      ),
    );
  }

  Widget _buildAlphabetScroller(List<String> sortedKeys) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split('');

        void updateDrag(Offset localPosition) {
          final letterHeight = constraints.maxHeight / alphabet.length;
          final index = (localPosition.dy / letterHeight)
              .floor()
              .clamp(0, alphabet.length - 1);
          final letter = alphabet[index];

          if (_dragState.value.letter != letter) {
            _dragState.value = _DragState(
              letter,
              (index * letterHeight) + (letterHeight / 2),
            );
            _scrollTo(letter, animate: false);
          } else {
            _dragState.value = _DragState(
              letter,
              (index * letterHeight) + (letterHeight / 2),
            );
          }
        }

        return Stack(
          clipBehavior: Clip.none,
          children: [
            GestureDetector(
              onVerticalDragDown: (details) => updateDrag(details.localPosition),
              onVerticalDragUpdate: (details) => updateDrag(details.localPosition),
              onVerticalDragEnd: (details) => _dragState.value = const _DragState(null, 0.0),
              onVerticalDragCancel: () => _dragState.value = const _DragState(null, 0.0),
              onTapUp: (details) => _dragState.value = const _DragState(null, 0.0),
              child: Container(
                width: 22,
                color: Colors.transparent,
                padding: const EdgeInsets.only(right: 6.0),
                alignment: Alignment.center,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: alphabet.map((l) {
                    return Text(
                      l,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: Color(0xFF8E8E93),
                        fontWeight: FontWeight.w600,
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            // Floating bubble without any blue glow or colored tint
            ValueListenableBuilder<_DragState>(
              valueListenable: _dragState,
              builder: (context, state, child) {
                if (state.letter == null) {
                  return const SizedBox.shrink();
                }
                return Positioned(
                  right: 36,
                  top: state.offset - 22,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFF2C2C2E), // Apple Dark Graphite
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.5),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      state.letter!,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchQuery.trim().toLowerCase();
    final isSearching = query.isNotEmpty;

    // Filter countries based on query
    List<CountryInfo> results = widget.countries.where((c) {
      if (!isSearching) return true;
      final nameMatches = c.name.toLowerCase().contains(query);
      final codeMatches = c.dialCode.contains(query);
      return nameMatches || codeMatches;
    }).toList();

    // Sort: if searching, sort by closest match to the top!
    if (isSearching) {
      results.sort((a, b) {
        final aName = a.name.toLowerCase();
        final bName = b.name.toLowerCase();

        // 1. Exact name match first
        if (aName == query && bName != query) return -1;
        if (bName == query && aName != query) return 1;

        // 2. Starts with query (e.g. "ind" -> "india" before "indonesia" before contains)
        final aStarts = aName.startsWith(query);
        final bStarts = bName.startsWith(query);
        if (aStarts && !bStarts) return -1;
        if (!aStarts && bStarts) return 1;

        // 3. Dial code match (e.g. "+91")
        final aCodeStarts = a.dialCode.startsWith(query) || a.dialCode.replaceAll('+', '').startsWith(query);
        final bCodeStarts = b.dialCode.startsWith(query) || b.dialCode.replaceAll('+', '').startsWith(query);
        if (aCodeStarts && !bCodeStarts) return -1;
        if (!aCodeStarts && bCodeStarts) return 1;

        // 4. Shorter length match first
        final lenDiff = aName.length.compareTo(bName.length);
        if (lenDiff != 0) return lenDiff;

        return aName.compareTo(bName);
      });
    } else {
      results.sort((a, b) => a.name.compareTo(b.name));
    }

    // Grouping by letter (only for regular browsing when not searching)
    final Map<String, List<CountryInfo>> grouped = {};
    if (!isSearching) {
      for (var c in results) {
        final letter = c.name[0].toUpperCase();
        if (!grouped.containsKey(letter)) {
          grouped[letter] = [];
        }
        grouped[letter]!.add(c);
      }
    }
    final sortedKeys = grouped.keys.toList()..sort();

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: Color(0xFF141416),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // Drag handle pill
          Center(
            child: Container(
              width: 36,
              height: 4.5,
              margin: const EdgeInsets.only(top: 10, bottom: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF38383A),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),

          // Header Row: Syne title on Left, Sleek Circular Close Button on Right
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 4.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Country / Region',
                  style: GoogleFonts.syne(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: -0.4,
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: const BoxDecoration(
                      color: Color(0xFF242426),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      LucideIcons.x,
                      color: Color(0xFFD1D1D6),
                      size: 16,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Search Bar without any blue border or blue glow
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(
                    LucideIcons.search,
                    color: Color(0xFF8E8E93),
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (val) => setState(() => _searchQuery = val),
                      cursorColor: Colors.white, // Pure white cursor, no blue glow
                      cursorWidth: 2.0,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w400,
                      ),
                      decoration: const InputDecoration(
                        filled: false,
                        fillColor: Colors.transparent,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        hintText: 'Search country or dial code',
                        hintStyle: TextStyle(
                          color: Color(0xFF636366),
                          fontSize: 15,
                          fontWeight: FontWeight.w400,
                        ),
                        contentPadding: EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                  if (_searchQuery.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                      child: const Icon(
                        LucideIcons.xCircle,
                        size: 16,
                        color: Color(0xFF8E8E93),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // Main Content Area:
          // If searching: display closest matches directly at the top in a single card (no middle-stuck layout).
          // If not searching: display grouped A-Z lists with the sleek alphabet scroller on the right.
          Expanded(
            child: isSearching
                ? (results.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.only(top: 48.0),
                          child: Text(
                            'No results found',
                            style: TextStyle(
                              color: Color(0xFF8E8E93),
                              fontSize: 16,
                            ),
                          ),
                        ),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 8.0),
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF1C1C1E),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            children: List.generate(results.length, (i) {
                              final c = results[i];
                              final isLast = i == results.length - 1;
                              final isSelected = c.dialCode == widget.selectedCountry.dialCode &&
                                  c.name == widget.selectedCountry.name;
                              return _buildCountryItem(c, isSelected, isLast, i == 0);
                            }),
                          ),
                        ),
                      ))
                : Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20.0,
                            vertical: 6.0,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: sortedKeys.map((letter) {
                              final countriesInGroup = grouped[letter]!;
                              return Container(
                                key: _letterKeys[letter] ??= GlobalKey(),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Group letter header
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        left: 6.0,
                                        bottom: 6.0,
                                        top: 14.0,
                                      ),
                                      child: Text(
                                        letter,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF8E8E93),
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ),

                                    // Group card
                                    Container(
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1C1C1E),
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Column(
                                        children: List.generate(
                                          countriesInGroup.length,
                                          (i) {
                                            final c = countriesInGroup[i];
                                            final isLast = i == countriesInGroup.length - 1;
                                            final isSelected = c.dialCode == widget.selectedCountry.dialCode &&
                                                c.name == widget.selectedCountry.name;
                                            return _buildCountryItem(c, isSelected, isLast, i == 0);
                                          },
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ),

                      // Alphabet Scroller on Right Edge
                      _buildAlphabetScroller(sortedKeys),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
