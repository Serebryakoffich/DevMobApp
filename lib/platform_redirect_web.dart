import 'package:web/web.dart' as web;
void redirect(String url) => web.window.location.href = url;
void cleanUrl() =>
    web.window.history.replaceState(null, '', web.window.location.pathname);
