import 'package:flutter/material.dart';
import 'package:hktransports/app/notice_link.dart';
import 'package:hktransports/bus/notice/notice_service.dart';
import 'package:hktransports/bus/state/app_settings.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:provider/provider.dart';

/// Every notice the HK Bus ETA feed publishes, on a page of its own.
///
/// A card on the home page could only show the first notice and could be
/// dismissed, and a dismissed notice was gone for good: the reader who closed it
/// to get at the routes had no way back to what it said. A page keeps them all,
/// and nothing here closes them, so the feed alone decides what is listed.
class NoticesPage extends StatefulWidget {
  const NoticesPage({super.key});

  @override
  State<NoticesPage> createState() => _NoticesPageState();
}

class _NoticesPageState extends State<NoticesPage> {
  final NoticeService _service = NoticeService();
  Future<List<AppNotice>>? _notices;
  bool _showing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The branches are kept alive behind an `IndexedStack`, so nothing here is
    // rebuilt when the page is opened again. Reading the feed on every visit is
    // what keeps a notice the feed has added since from waiting for a relaunch.
    final bool showing = TickerMode.valuesOf(context).enabled;
    if (showing && !_showing) _notices = _service.load();
    _showing = showing;
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final Future<List<AppNotice>>? notices = _notices;
    if (notices == null) return const Center(child: M3ELoadingIndicator());
    return FutureBuilder<List<AppNotice>>(
      future: notices,
      builder: (BuildContext context, AsyncSnapshot<List<AppNotice>> snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: M3ELoadingIndicator());
        }
        final List<AppNotice> notices = snapshot.data ?? const <AppNotice>[];
        if (notices.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                snapshot.hasError
                    ? settings.text('無法載入通告', 'Unable to load notices')
                    : settings.text('暫無通告', 'No notices'),
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return ListView.builder(
          // The toolbar floats over the list, so the last card clears it.
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 112),
          // One extra row for the line that names where the feed comes from.
          itemCount: notices.length + 1,
          itemBuilder: (BuildContext context, int index) =>
              index < notices.length
              ? _NoticeCard(notice: notices[index])
              : _NoticeSource(settings: settings),
        );
      },
    );
  }
}

/// Where these notices come from.
///
/// The notices are HK Bus ETA's own, not this app's or an operator's, so the
/// page says whose they are: a reader passing one on needs to name the source,
/// and a wrong notice is answered there rather than here.
class _NoticeSource extends StatelessWidget {
  const _NoticeSource({required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 16, right: 16),
      child: Text(
        settings.text('資料來源：notice.hkbus.app', 'Data from: notice.hkbus.app'),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.notice});

  final AppNotice notice;

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = context.watch<AppSettings>();
    final List<String> content = notice.content(settings.language);
    if (content.isEmpty) return const SizedBox.shrink();
    final String link = notice.link(settings.language).isNotEmpty
        ? notice.link(settings.language)
        : notice.url;
    return Card.filled(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        // One notice icon for the page, the same one the toolbar shows: the
        // feed's warning triangle reads as an alert about the app rather than
        // as an announcement from it, and a bell reads as a notification to
        // clear rather than something to read.
        leading: const Icon(Icons.article_outlined),
        title: Text(content.first),
        subtitle: content.length > 1 ? Text(content.skip(1).join('\n')) : null,
        onTap: link.isEmpty
            ? null
            : () => openNotice(context, url: link, title: content.first),
      ),
    );
  }
}
