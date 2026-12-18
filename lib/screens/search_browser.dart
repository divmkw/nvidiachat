import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../services/web_search.dart';

class SearchBrowser extends StatefulWidget {
  final String query;
  const SearchBrowser(this.query, {super.key});
  @override
  State<SearchBrowser> createState() => _SearchBrowserState();
}

class _SearchBrowserState extends State<SearchBrowser> {
  late final WebViewController browser;
  String host = 'duckduckgo.com';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    browser = WebViewController();
    open();
  }

  Future<void> open() async {
    await browser.setJavaScriptMode(JavaScriptMode.unrestricted);
    await browser.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          final url = Uri.tryParse(request.url);
          return url != null && WebSearch.readable(url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
        onPageStarted: (_) {
          if (mounted) setState(() => loading = true);
        },
        onPageFinished: (url) {
          if (mounted) {
            setState(() {
              host = Uri.tryParse(url)?.host ?? '';
              loading = false;
            });
          }
        },
      ),
    );
    if (mounted) {
      await browser.loadRequest(
        Uri.https('duckduckgo.com', '/', {'q': widget.query}),
      );
    }
  }

  Future<void> select() async {
    try {
      final url = Uri.tryParse(await browser.currentUrl() ?? '');
      if (url == null ||
          !WebSearch.readable(url) ||
          url.host != host ||
          host == 'duckduckgo.com' ||
          host.endsWith('.duckduckgo.com')) {
        throw const FormatException();
      }
      final value = await browser.runJavaScriptReturningResult(
        "(document.querySelector('article, main') || document.body).innerText.slice(0, 4200)",
      );
      var text = value.toString();
      if (text.startsWith('"') && text.endsWith('"')) {
        text = jsonDecode(text) as String;
      }
      if (text.trim().isEmpty || await browser.currentUrl() != url.toString()) {
        throw const FormatException();
      }
      if (mounted) {
        Navigator.pop(context, SearchHit(host, 'Page extract: $text', url));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Open a public result and wait for the page to load.',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(host),
      actions: [
        TextButton(
          onPressed: loading ? null : select,
          child: const Text('Use this page'),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text(
              'Open a public result. Use this page sends up to 4,200 characters of page text to your chat provider. Avoid private pages.',
            ),
          ),
          if (loading) const LinearProgressIndicator(),
          Expanded(child: WebViewWidget(controller: browser)),
        ],
      ),
    ),
  );
}
