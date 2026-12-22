part of 'branch_device_home_screen.dart';

const _operatorBar = Color(0xFF08274E);
const _operatorNavy = Color(0xFF082F61);
const _operatorText = Color(0xFF526984);
const _operatorCanvas = Color(0xFFF3F6FB);
const _operatorLine = Color(0xFFDFE8F2);
const _operatorControl = Color(0xFFEAF1FB);

class _OperatorChoice {
  const _OperatorChoice({
    required this.name,
    required this.role,
    this.state,
    this.onTap,
  });

  final String name, role;
  final String? state;
  final VoidCallback? onTap;
}

class _OperatorSelection extends StatefulWidget {
  const _OperatorSelection({
    super.key,
    required this.branchName,
    required this.deviceName,
    required this.photoUrl,
    required this.connectionLabel,
    required this.verified,
    required this.offline,
    required this.loading,
    required this.teamUnavailable,
    required this.error,
    required this.operators,
    required this.orderCount,
    required this.onRefresh,
    required this.onRetryNotifications,
    required this.onPinSetup,
    required this.actions,
  });

  final String branchName, deviceName, connectionLabel;
  final String? photoUrl, error;
  final bool verified, offline, loading, teamUnavailable;
  final List<_OperatorChoice> operators;
  final int? orderCount;
  final Future<void> Function()? onRefresh, onRetryNotifications;
  final VoidCallback? onPinSetup;
  final List<Widget> actions;

  @override
  State<_OperatorSelection> createState() => _OperatorSelectionState();
}

class _OperatorSelectionState extends State<_OperatorSelection> {
  final _search = TextEditingController();
  bool _refreshing = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _normalized(String value) => value
      .trim()
      .replaceAll(RegExp(r'[\u064B-\u065F\u0640]'), '')
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'\s+'), ' ')
      .toLowerCase();

  void _clearSearch() {
    _search.clear();
    setState(() {});
  }

  Future<void> _refresh() async {
    if (_refreshing || widget.onRefresh == null) return;
    setState(() => _refreshing = true);
    try {
      await widget.onRefresh!();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _showHelp() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final setup = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (sheet) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('مساعدة الدخول',
                  style: TextStyle(
                      color: _operatorNavy,
                      fontSize: 20,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              for (final (title, description) in const [
                (
                  'نسيت رمز الدخول',
                  'اختر اسمك ثم اضغط على «نسيت PIN» إذا ظهر الخيار. أكمل التحقق برقمك المسجّل.'
                ),
                (
                  'أستخدم الجهاز لأول مرة',
                  'اختر اسمك واتبع خطوات التحقق وقبول التعيين أو إعداد رمز الدخول عند طلبه.'
                ),
                (
                  'لم أجد اسمي',
                  'تأكّد من اسم الفرع وحدّث القائمة. إذا بقي الاسم غير ظاهر، اطلب من المالك مراجعة تعيينك وصلاحيات التشغيل.'
                ),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: _operatorCanvas,
                    borderRadius: BorderRadius.circular(13),
                    clipBehavior: Clip.antiAlias,
                    child: ExpansionTile(
                      shape: const Border(),
                      collapsedShape: const Border(),
                      title: Text(title,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      expandedAlignment: AlignmentDirectional.centerStart
                          .resolve(Directionality.of(sheet)),
                      children: [
                        Text(description,
                            style: const TextStyle(color: _operatorText)),
                      ],
                    ),
                  ),
                ),
              if (widget.onPinSetup != null)
                FilledButton(
                  onPressed: () => Navigator.pop(sheet, true),
                  child: const Text('إعداد PIN'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(sheet),
                child: const Text('العودة إلى الأسماء'),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && setup == true) widget.onPinSetup?.call();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: _operatorBar,
        body: LayoutBuilder(builder: (context, constraints) {
          final mobile = constraints.maxWidth < 670;
          final tight = constraints.maxWidth < 370;
          final dense = constraints.maxHeight < (mobile ? 650 : 535);
          final big =
              constraints.maxWidth >= 1500 && constraints.maxHeight >= 800;
          final tablet = !mobile && constraints.maxWidth < 1040;
          final pad = tight ? 14.0 : (mobile ? 18.0 : 28.0);
          final many = widget.operators.length > 4;
          final pickerLimit = mobile
              ? 540.0
              : many
                  ? (big
                      ? 1350.0
                      : tablet
                          ? 710.0
                          : 1030.0)
                  : (big
                      ? 710.0
                      : tablet
                          ? 558.0
                          : 614.0);
          final safePadding = MediaQuery.paddingOf(context);
          final pickerWidth =
              (constraints.maxWidth - safePadding.horizontal - pad * 2)
                  .clamp(0.0, pickerLimit)
                  .toDouble();
          final query = many ? _normalized(_search.text) : '';
          final matches = widget.operators
              .asMap()
              .entries
              .where((item) => _normalized(item.value.name).contains(query));
          final showRoster = !widget.offline && widget.operators.isNotEmpty;
          final scrollable = RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(
                    child: _summary(context, mobile, dense, pad)),
                SliverLayoutBuilder(
                  builder: (_, viewport) => SliverToBoxAdapter(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (viewport.viewportMainAxisExtent -
                                viewport.precedingScrollExtent)
                            .clamp(0.0, viewport.viewportMainAxisExtent),
                      ),
                      child: ColoredBox(
                        color: _operatorCanvas,
                        child: SafeArea(
                          top: false,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                                pad,
                                dense
                                    ? 16
                                    : mobile
                                        ? 28
                                        : 36,
                                pad,
                                22),
                            child: Align(
                              alignment: mobile
                                  ? Alignment.topCenter
                                  : Alignment.center,
                              child: ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: pickerWidth),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (widget.onRetryNotifications != null)
                                      _notice(
                                        text: 'تنبيهات الطلبات غير مربوطة',
                                        icon: Icons.notifications_off_outlined,
                                        label: 'إعادة الربط',
                                        onTap: widget.onRetryNotifications,
                                      ),
                                    if (widget.error != null && !widget.offline)
                                      _notice(
                                        text: widget.error!,
                                        icon: Icons.info_outline,
                                        label: 'إعادة المحاولة',
                                        onTap: widget.onRefresh == null
                                            ? null
                                            : _refresh,
                                        isError: true,
                                      ),
                                    if (widget.offline)
                                      _emptyPanel(
                                        icon: Icons.wifi_off_rounded,
                                        title: 'تعذّر الاتصال',
                                        description: widget.error ??
                                            'تحقق من الإنترنت ثم أعد المحاولة لتحديث قائمة المشغّلين.',
                                        action: 'إعادة المحاولة',
                                        onTap: _refreshing ? null : _refresh,
                                      )
                                    else if (showRoster) ...[
                                      Text(
                                        'من سيبدأ العمل؟',
                                        textAlign: mobile
                                            ? TextAlign.start
                                            : TextAlign.center,
                                        style: TextStyle(
                                          fontSize: dense
                                              ? 22
                                              : mobile
                                                  ? 24
                                                  : many || tablet
                                                      ? 27
                                                      : big
                                                          ? 34
                                                          : 31,
                                          fontWeight: FontWeight.w700,
                                          color: _operatorNavy,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        'اختر اسمك ثم أدخل رمز الدخول الشخصي.',
                                        textAlign: mobile
                                            ? TextAlign.start
                                            : TextAlign.center,
                                        style: TextStyle(
                                          fontSize: mobile || dense ? 14 : 16,
                                          color: _operatorText,
                                        ),
                                      ),
                                      if (many)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 17),
                                          child: _searchField(),
                                        ),
                                      SizedBox(
                                          height: dense
                                              ? 14
                                              : mobile
                                                  ? 20
                                                  : 26),
                                      if (matches.isEmpty)
                                        _emptyPanel(
                                          title: 'لم نجد اسمًا مطابقًا',
                                          action: 'عرض جميع الأسماء',
                                          onTap: _clearSearch,
                                        )
                                      else
                                        _operatorGrid(
                                          matches,
                                          maxWidth: pickerWidth,
                                          columns: mobile
                                              ? 1
                                              : many
                                                  ? (big
                                                      ? 4
                                                      : tablet
                                                          ? 2
                                                          : 3)
                                                  : 2,
                                          compact: mobile || many || dense,
                                          dense: dense,
                                          big: big,
                                        ),
                                    ] else if (!widget.loading &&
                                        widget.error == null)
                                      _emptyPanel(
                                        icon: Icons.group_outlined,
                                        title: 'لا توجد أسماء متاحة حاليًا',
                                        description: widget.teamUnavailable
                                            ? 'تعذّر التحقق من تخويلات الفريق. حدّث القائمة للمحاولة مجددًا.'
                                            : 'اطلب من المالك مراجعة تعيينات وصلاحيات التشغيل لهذا الفرع، ثم حدّث القائمة.',
                                        action: 'تحديث القائمة',
                                        onTap: _refreshing ? null : _refresh,
                                      ),
                                    if (showRoster && widget.teamUnavailable)
                                      const Padding(
                                        padding: EdgeInsets.only(top: 12),
                                        child: Text(
                                            'تعذّر التحقق من تخويلات الفريق. حدّث القائمة للمحاولة مجددًا.',
                                            style: TextStyle(
                                                color: _operatorText)),
                                      ),
                                    if (!widget.loading)
                                      Padding(
                                        padding: EdgeInsets.only(
                                            top: dense ? 8 : 17),
                                        child: Center(
                                          child: TextButton.icon(
                                            onPressed: _showHelp,
                                            icon: const Icon(
                                                Icons.help_outline_rounded,
                                                size: 19),
                                            label: const Text(
                                                'مساعدة الدخول وإعداد PIN',
                                                style: TextStyle(
                                                    fontSize: 14,
                                                    fontWeight:
                                                        FontWeight.w700)),
                                            style: TextButton.styleFrom(
                                                minimumSize:
                                                    const Size(48, 46)),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
          return Column(children: [
            _header(context, pad: pad, mobile: mobile, dense: dense),
            if (widget.loading)
              const LinearProgressIndicator(
                minHeight: 2,
                color: Color(0xFFFFCB26),
                backgroundColor: _operatorControl,
              ),
            Expanded(
              child: ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
                child: ColoredBox(color: Colors.white, child: scrollable),
              ),
            ),
          ]);
        }),
      );

  Widget _header(
    BuildContext context, {
    required double pad,
    required bool mobile,
    required bool dense,
  }) {
    final online = widget.verified;
    return Material(
      color: _operatorBar,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsetsDirectional.only(start: pad, end: pad - 5),
          child: ConstrainedBox(
            constraints: BoxConstraints(
                minHeight: dense
                    ? 50
                    : mobile
                        ? 56
                        : 64),
            child: IconTheme(
              data: const IconThemeData(color: Colors.white),
              child: Row(children: [
                if (ModalRoute.of(context)?.impliesAppBarDismissal ?? false)
                  const BackButton(color: Colors.white),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Row(children: [
                        Image.asset('assets/images/wizz-wordmark-blue.png',
                            width: mobile ? 57 : 68,
                            height: 29,
                            fit: BoxFit.contain,
                            color: Colors.white,
                            colorBlendMode: BlendMode.srcIn,
                            excludeFromSemantics: true),
                        Container(
                          width: 1,
                          height: 21,
                          margin: EdgeInsets.symmetric(
                              horizontal: mobile ? 10 : 16),
                          color: Colors.white24,
                        ),
                        Text('تشغيل النشاط',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: mobile ? 15 : 17,
                              fontWeight: FontWeight.w700,
                            )),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: mobile ? 106 : 152),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      color: online || widget.loading
                          ? const Color(0xFF163B60)
                          : const Color(0xFF553D2D),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.circle,
                            size: 8,
                            color: online
                                ? const Color(0xFF45DCAA)
                                : widget.loading
                                    ? Colors.white60
                                    : const Color(0xFFFFC06E)),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(widget.connectionLabel,
                              maxLines: 2,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ]),
                    ),
                  ),
                ),
                for (final action in widget.actions)
                  IconTheme.merge(
                    data: const IconThemeData(color: Colors.white, size: 21),
                    child: action,
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _summary(BuildContext context, bool mobile, bool dense, double pad) {
    final photo = Uri.tryParse(widget.photoUrl?.trim() ?? '');
    final size = dense
        ? 41.0
        : mobile
            ? 48.0
            : 53.0;
    const placeholder = ColoredBox(
      color: _operatorControl,
      child:
          Center(child: Icon(Icons.storefront_outlined, color: _operatorNavy)),
    );
    final branch = Row(children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: SizedBox.square(
          dimension: size,
          child: photo != null && photo.scheme == 'https' && photo.hasAuthority
              ? Image.network(photo.toString(),
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, __, ___) => placeholder)
              : placeholder,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.branchName,
              style: TextStyle(
                  color: _operatorNavy,
                  fontSize: dense ? 17 : 20,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(widget.deviceName,
                    style: const TextStyle(fontSize: 13, color: _operatorText)),
                if (widget.verified) ...[
                  const Icon(Icons.circle, size: 3, color: Color(0xFF98AABD)),
                  const Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.verified_user_outlined,
                        size: 15, color: Color(0xFF227C63)),
                    SizedBox(width: 4),
                    Text('جهاز معتمد',
                        style: TextStyle(fontSize: 13, color: _operatorText)),
                  ]),
                ],
              ]),
        ]),
      ),
    ]);
    final reception = widget.orderCount == null
        ? null
        : _incoming(context, widget.orderCount!, mobile);
    return DecoratedBox(
      decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(bottom: BorderSide(color: _operatorLine))),
      child: SafeArea(
        top: false,
        bottom: false,
        minimum: EdgeInsets.symmetric(horizontal: pad),
        child: Align(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1350),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: dense ? 10 : 17),
              child: mobile
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                          branch,
                          if (reception != null) ...[
                            SizedBox(height: dense ? 9 : 15),
                            reception,
                          ],
                        ])
                  : Row(children: [
                      Expanded(child: branch),
                      if (reception != null) ...[
                        const SizedBox(width: 20),
                        Flexible(
                            flex: 0,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 300),
                              child: reception,
                            )),
                      ],
                    ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _incoming(BuildContext context, int count, bool mobile) {
    final highlighted = count > 0 && widget.verified;
    final ink = highlighted ? const Color(0xFF624513) : const Color(0xFF415C78);
    final number = MaterialLocalizations.of(context).formatDecimal(count);
    final label = widget.offline
        ? 'تعذّر تحديث الطلبات'
        : !widget.verified
            ? 'جارٍ تحديث الطلبات'
            : switch (count) {
                0 => 'لا توجد طلبات جديدة',
                1 => 'طلب جديد واحد',
                2 => 'طلبان جديدان',
                >= 3 && <= 10 => '$number طلبات جديدة',
                _ => '$number طلبًا جديدًا',
              };
    return Semantics(
      liveRegion: true,
      child: Material(
        color: highlighted ? const Color(0xFFFFF6D9) : const Color(0xFFEFF4FA),
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(10, 3, 4, 3),
          child: Row(
              mainAxisSize: mobile ? MainAxisSize.max : MainAxisSize.min,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: highlighted
                        ? const Color(0xFFFFCB26)
                        : const Color(0xFFE1EBF7),
                  ),
                  child: Icon(
                      widget.offline
                          ? Icons.wifi_off_rounded
                          : Icons.receipt_long_outlined,
                      size: 19,
                      color: ink),
                ),
                const SizedBox(width: 8),
                Flexible(
                  fit: mobile ? FlexFit.tight : FlexFit.loose,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(label,
                            style: TextStyle(
                                fontSize: 14,
                                color: ink,
                                fontWeight: FontWeight.w700)),
                        if (widget.offline && count > 0)
                          Text('آخر عدد معروف: $number',
                              style: TextStyle(color: ink, fontSize: 12)),
                      ]),
                ),
                SizedBox(width: mobile ? 8 : 15),
                IconButton(
                  tooltip: 'تحديث الاستقبال',
                  onPressed:
                      _refreshing || widget.onRefresh == null ? null : _refresh,
                  color: ink,
                  icon: _refreshing
                      ? SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: ink))
                      : const Icon(Icons.refresh_rounded, size: 22),
                ),
              ]),
        ),
      ),
    );
  }

  Widget _searchField() => Align(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 550),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم',
              prefixIcon:
                  const Icon(Icons.search_rounded, color: _operatorText),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'مسح البحث',
                      onPressed: _clearSearch,
                      icon: const Icon(Icons.close_rounded),
                    ),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                  borderSide: const BorderSide(color: Color(0xFFD5DFEB))),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                  borderSide: const BorderSide(color: Color(0xFFD5DFEB))),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                  borderSide:
                      const BorderSide(color: Color(0xFF3682DE), width: 2)),
            ),
          ),
        ),
      );

  Widget _operatorGrid(
    Iterable<MapEntry<int, _OperatorChoice>> choices, {
    required double maxWidth,
    required int columns,
    required bool compact,
    required bool dense,
    required bool big,
  }) {
    final gap = columns == 1 ? (dense ? 9.0 : 13.0) : (compact ? 15.0 : 20.0);
    final width = (maxWidth - (columns - 1) * gap) / columns;
    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: [
        for (final entry in choices)
          SizedBox(
            width: width,
            child: _operatorCard(entry.value, entry.key,
                compact: compact, dense: dense, big: big),
          ),
      ],
    );
  }

  Widget _operatorCard(
    _OperatorChoice operator,
    int index, {
    required bool compact,
    required bool dense,
    required bool big,
  }) {
    final radius = BorderRadius.circular(compact ? 17 : 22);
    final avatar = _OperatorAvatar(
        name: operator.name,
        index: index,
        size: compact
            ? (dense
                ? 44
                : big
                    ? 60
                    : 52)
            : (big ? 86 : 78));
    const arrow = Icon(Icons.chevron_right_rounded, color: Color(0xFF6B829E));
    final identity = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          compact ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Text(operator.name,
            textAlign: compact ? TextAlign.start : TextAlign.center,
            style: TextStyle(
                color: _operatorNavy,
                fontSize: compact
                    ? 18
                    : big
                        ? 23
                        : 21,
                fontWeight: FontWeight.w700)),
        if (operator.role.isNotEmpty || operator.state != null)
          Text.rich(
            TextSpan(children: [
              TextSpan(text: operator.role),
              if (operator.state != null)
                TextSpan(
                    text: operator.role.isEmpty
                        ? operator.state
                        : ' · ${operator.state}',
                    style: const TextStyle(
                        color: Color(0xFF885607), fontWeight: FontWeight.w700)),
            ]),
            textAlign: compact ? TextAlign.start : TextAlign.center,
            style: TextStyle(fontSize: compact ? 13 : 14, color: _operatorText),
          ),
      ],
    );
    return Semantics(
      button: true,
      enabled: operator.onTap != null,
      child: Material(
        color: Colors.white,
        elevation: 1,
        shadowColor: const Color(0x18153C68),
        shape: RoundedRectangleBorder(
            borderRadius: radius, side: const BorderSide(color: _operatorLine)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: operator.onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
                minHeight: compact
                    ? (dense ? 76 : 87)
                    : big
                        ? 238
                        : 210),
            child: Padding(
              padding: compact
                  ? EdgeInsets.all(dense ? 11 : 14)
                  : const EdgeInsets.fromLTRB(16, 26, 16, 22),
              child: compact
                  ? Row(children: [
                      avatar,
                      const SizedBox(width: 13),
                      Expanded(child: identity),
                      const SizedBox(width: 6),
                      arrow,
                    ])
                  : Stack(
                      alignment: Alignment.center,
                      children: [
                        Column(mainAxisSize: MainAxisSize.min, children: [
                          avatar,
                          const SizedBox(height: 16),
                          SizedBox(width: double.infinity, child: identity),
                        ]),
                        PositionedDirectional(top: 0, end: 0, child: arrow),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _notice(
          {required String text,
          required IconData icon,
          required String label,
          required VoidCallback? onTap,
          bool isError = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: isError ? const Color(0xFFFFF0EF) : const Color(0xFFFFF6D9),
          borderRadius: BorderRadius.circular(14),
          child: ListTile(
            leading: Icon(icon,
                color: isError
                    ? const Color(0xFF9B1C1C)
                    : const Color(0xFF825200)),
            title: Text(text),
            trailing: onTap == null
                ? null
                : TextButton(onPressed: onTap, child: Text(label)),
          ),
        ),
      );

  Widget _emptyPanel(
          {IconData? icon,
          required String title,
          String? description,
          required String action,
          required VoidCallback? onTap}) =>
      Align(
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 450),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _operatorLine)),
          child: Column(children: [
            if (icon != null) ...[
              CircleAvatar(
                  radius: 28,
                  backgroundColor: _operatorControl,
                  foregroundColor: _operatorNavy,
                  child: Icon(icon, size: 25)),
              const SizedBox(height: 12),
            ],
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: _operatorNavy,
                    fontSize: 20,
                    fontWeight: FontWeight.w700)),
            if (description != null) ...[
              const SizedBox(height: 7),
              Text(description,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _operatorText)),
            ],
            const SizedBox(height: 12),
            FilledButton(
                onPressed: onTap,
                style: FilledButton.styleFrom(minimumSize: const Size(156, 46)),
                child: Text(action)),
          ]),
        ),
      );
}

class _OperatorAvatar extends StatelessWidget {
  const _OperatorAvatar(
      {required this.name, required this.index, required this.size});

  final String name;
  final int index;
  final double size;

  @override
  Widget build(BuildContext context) {
    const colors = [
      (Color(0xFFE4EEFF), Color(0xFF174FA2)),
      (Color(0xFFFFF0C5), Color(0xFF865208)),
      (Color(0xFFE1F5F2), Color(0xFF147057)),
      (Color(0xFFEFEBFF), Color(0xFF6644A6)),
      (Color(0xFFFBE9E6), Color(0xFF954436)),
    ];
    final (background, foreground) = colors[index % colors.length];
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .take(2)
        .where((word) => word.isNotEmpty)
        .map((word) => word.characters.first.toUpperCase());
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: size / 2,
        backgroundColor: background,
        foregroundColor: foreground,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          textDirection: TextDirection.ltr,
          spacing: 4,
          children: [
            for (final initial in initials)
              Text(initial,
                  style: TextStyle(
                      fontSize: size * .36, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

class _OperatorPinEntry extends StatefulWidget {
  const _OperatorPinEntry({
    required this.name,
    required this.role,
    required this.branch,
    required this.canRecover,
    required this.showAvatar,
  });

  final String name, role, branch;
  final bool canRecover, showAvatar;

  @override
  State<_OperatorPinEntry> createState() => _OperatorPinEntryState();
}

class _OperatorPinEntryState extends State<_OperatorPinEntry> {
  final _pin = TextEditingController();
  static const _length = 6;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _submit() {
    if (_pin.text.length == _length) Navigator.pop(context, _pin.text);
  }

  void _append(String digit) {
    if (_pin.text.length < _length) {
      final value = _pin.text + digit;
      _pin.value = TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length));
    }
  }

  void _erase() {
    if (_pin.text.isNotEmpty) {
      final value = _pin.text.substring(0, _pin.text.length - 1);
      _pin.value = TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length));
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _pin,
              builder: (context, value, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    const Expanded(
                        child: Text('رمز الدخول',
                            style: TextStyle(
                                color: _operatorNavy,
                                fontSize: 19,
                                fontWeight: FontWeight.w700))),
                    IconButton.filledTonal(
                        tooltip: 'رجوع',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded)),
                  ]),
                  if (widget.showAvatar) ...[
                    const SizedBox(height: 6),
                    _OperatorAvatar(name: widget.name, index: 0, size: 59),
                  ],
                  const SizedBox(height: 7),
                  Text('فتح مهام ${widget.name}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: _operatorNavy,
                          fontSize: 20,
                          fontWeight: FontWeight.w700)),
                  Text(
                      [widget.branch, if (widget.role.isNotEmpty) widget.role]
                          .join(' · '),
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(fontSize: 14, color: _operatorText)),
                  const SizedBox(height: 12),
                  SizedBox(
                    key: const ValueKey('operator-pin-field'),
                    width: 290,
                    height: 52,
                    child: Stack(fit: StackFit.expand, children: [
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: _operatorCanvas,
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(color: _operatorLine),
                          ),
                          child: ExcludeSemantics(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              textDirection: TextDirection.ltr,
                              children: [
                                for (var i = 0; i < _length; i++)
                                  Container(
                                      key: ValueKey(('operator-pin-dot', i)),
                                      width: 14,
                                      height: 14,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: i < value.text.length
                                            ? _operatorNavy
                                            : null,
                                        border: Border.all(
                                          color: i < value.text.length
                                              ? _operatorNavy
                                              : const Color(0xFFB4C6D9),
                                          width: 2,
                                        ),
                                      )),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        label: 'PIN الشخصي',
                        child: TextField(
                          controller: _pin,
                          autofocus: true,
                          obscureText: true,
                          showCursor: false,
                          keyboardType: TextInputType.none,
                          enableSuggestions: false,
                          autocorrect: false,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(color: Colors.transparent),
                          inputFormatters: [
                            asciiDecimalInputFormatter,
                            LengthLimitingTextInputFormatter(_length),
                          ],
                          onSubmitted: (_) => _submit(),
                          decoration: const InputDecoration(
                            isCollapsed: true,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                          ),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 290),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Column(children: [
                        for (var row = 0; row < 4; row++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 7),
                            child: Row(children: [
                              for (var column = 0; column < 3; column++) ...[
                                if (column > 0) const SizedBox(width: 8),
                                Expanded(
                                    child: row < 3
                                        ? _digit('${row * 3 + column + 1}')
                                        : switch (column) {
                                            0 => widget.canRecover
                                                ? TextButton(
                                                    onPressed: () =>
                                                        Navigator.pop(
                                                            context, 'recover'),
                                                    child: const Text(
                                                        'نسيت PIN',
                                                        textAlign:
                                                            TextAlign.center,
                                                        style: TextStyle(
                                                            fontSize: 12)))
                                                : const SizedBox(),
                                            1 => _digit('0'),
                                            _ => IconButton(
                                                tooltip: 'حذف رقم',
                                                onPressed: value.text.isEmpty
                                                    ? null
                                                    : _erase,
                                                icon: const Icon(
                                                    Icons.backspace_outlined)),
                                          }),
                              ],
                            ]),
                          ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 4),
                  FilledButton(
                    onPressed: value.text.length == _length ? _submit : null,
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(47),
                        backgroundColor: _operatorNavy),
                    child: const Text('فتح المهام'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _digit(String digit) => TextButton(
        onPressed: () => _append(digit),
        style: TextButton.styleFrom(
          backgroundColor: _operatorCanvas,
          foregroundColor: _operatorNavy,
          minimumSize: const Size(0, 47),
          textStyle: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        ),
        child: Text(digit),
      );
}
