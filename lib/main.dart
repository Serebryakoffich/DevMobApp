import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'platform_redirect_stub.dart'
    if (dart.library.js_interop) 'platform_redirect_web.dart' as platform;

const supabaseUrl = 'https://lzuiudntsxcorceiriqa.supabase.co';
const supabaseKey = 'sb_publishable_dT4ixQgQjDctJucWPDTjAw_mWT_Q0ZA';
const yandexAppId = 'e282d02bec71452bb88fd995aa6814ba';

final db = Supabase.instance.client;

String sha256Hex(String s) => sha256.convert(utf8.encode(s)).toString();
String fmtDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
String isoDate(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

const loadDelay = Duration(milliseconds: 2500);

Future<T> withDelay<T>(Future<T> work) async {
  final r = await Future.wait<dynamic>([work, Future.delayed(loadDelay)]);
  return r[0] as T; // ждём И работу, И таймер → анимация видна минимум loadDelay
}

Widget loadingView(String text) => Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Image.asset('assets/loading.gif', width: 160,
            errorBuilder: (_, _, _) => const CircularProgressIndicator()),
        const SizedBox(height: 12),
        Text(text, style: const TextStyle(color: Colors.grey)),
      ]),
    );

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseKey);
  await handleYandexCallback();
  runApp(const MyApp());
}

Future<void> handleYandexCallback() async {
  if (!kIsWeb) return;
  final frag = Uri.base.fragment;
  if (frag.isEmpty) return;
  final p = Uri.splitQueryString(frag);
  final token = p['access_token'];
  if (token == null || p['state'] != 'yandex') return;
  platform.cleanUrl();
  String name = 'Яндекс пользователь';
  try {
    final r = await http.get(Uri.parse(
        'https://login.yandex.ru/info?format=json&oauth_token=$token'));
    if (r.statusCode == 200) {
      final j = jsonDecode(r.body);
      name = (j['display_name'] ?? j['login'] ?? j['default_email'] ?? name).toString();
    }
  } catch (_) {}
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('manual_session', jsonEncode({'provider': 'yandex', 'name': name}));
}

// NAVIGATOR авторизация
class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Список дел',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3ECF8E)),
          useMaterial3: true,
        ),
        home: const AuthScreen(),
      );
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool isLogin = true, busy = false, isErr = false, booting = true;
  String msg = '';
  final userCtrl = TextEditingController();
  final passCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    await Future.delayed(loadDelay);
    final s = db.auth.currentSession;
    if (s != null) {
      final m = s.user.userMetadata ?? {};
      _goHome({
        'provider': (s.user.appMetadata['provider'] ?? 'oauth').toString(),
        'name': (m['user_name'] ?? m['full_name'] ?? s.user.email ?? 'user').toString(),
      });
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('manual_session');
    if (raw != null) {
      final j = jsonDecode(raw);
      _goHome({'provider': j['provider'], 'name': j['name']});
      return;
    }
    if (mounted) setState(() { booting = false; });
  }

  void _goHome(Map<String, String> session) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => HomeScreen(session: session)));
    });
  }

  void show(String t, {bool err = false}) => setState(() { msg = t; isErr = err; });

  Future<void> submit() async {
    final username = userCtrl.text.trim();
    final password = passCtrl.text;
    if (username.isEmpty || password.isEmpty) return show('Заполните оба поля!', err: true);
    setState(() => busy = true);
    try {
      await Future.delayed(loadDelay);
      if (isLogin) {
        final rows = await db.from('users').select().eq('username', username).limit(1);
        if (rows.isEmpty) return show('Пользователь не найден!', err: true);
        if (rows[0]['password'] != sha256Hex(password)) return show('Неверный пароль!', err: true);
      } else {
        final ex = await db.from('users').select('id').eq('username', username).limit(1);
        if (ex.isNotEmpty) return show('Такой username уже занят!', err: true);
        await db.from('users').insert({'username': username, 'password': sha256Hex(password)});
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('manual_session', jsonEncode({'provider': 'local', 'name': username}));
      _goHome({'provider': 'local', 'name': username});
    } catch (e) {
      show('Ошибка: $e', err: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

    Future<void> githubLogin() async {
  if (!kIsWeb) { show('GitHub-вход доступен в web-версии', err: true); return; }
  await db.auth.signInWithOAuth(OAuthProvider.github,
      redirectTo: Uri.base.origin + Uri.base.path);
    }

    void yandexLogin() {
        if (!kIsWeb) { show('Яндекс-вход доступен в web-версии', err: true); return; }
        final redirect = Uri.base.origin + Uri.base.path;
        platform.redirect(
            'https://oauth.yandex.ru/authorize?response_type=token&client_id=$yandexAppId'
            '&redirect_uri=${Uri.encodeComponent(redirect)}&state=yandex');
    }

  @override
  Widget build(BuildContext context) {
    if (booting || busy) {
      return Scaffold(body: loadingView(booting ? 'Загружаем сессию…' : 'Входим…'));
    }
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Card(
              margin: const EdgeInsets.all(16),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(isLogin ? 'Вход' : 'Регистрация',
                        style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 16),
                    TextField(controller: userCtrl,
                        decoration: const InputDecoration(labelText: 'Username', border: OutlineInputBorder())),
                    const SizedBox(height: 12),
                    TextField(controller: passCtrl, obscureText: true,
                        decoration: const InputDecoration(labelText: 'Пароль', border: OutlineInputBorder()),
                        onSubmitted: (_) => submit()),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: busy ? null : submit,
                        child: Text(isLogin ? 'Войти' : 'Создать аккаунт')),
                    if (msg.isNotEmpty)
                      Padding(padding: const EdgeInsets.only(top: 10),
                          child: Text(msg, style: TextStyle(color: isErr ? Colors.red : Colors.green))),
                    TextButton(onPressed: () => setState(() { isLogin = !isLogin; msg = ''; }),
                        child: Text(isLogin ? 'Нет аккаунта? Зарегистрироваться' : 'Уже есть аккаунт? Войти')),
                    const Divider(),
                    Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                      const Text('Или войдите через:', style: TextStyle(color: Colors.grey, fontSize: 13)),
                      TextButton(onPressed: githubLogin, child: const Text('GitHub', style: TextStyle(fontSize: 13))),
                      TextButton(onPressed: yandexLogin, child: const Text('Яндекс', style: TextStyle(fontSize: 13))),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// кабинет
class HomeScreen extends StatefulWidget {
  final Map<String, String> session;
  const HomeScreen({super.key, required this.session});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final titleCtrl = TextEditingController();
  DateTime? deadline;
  int? editingId;
  String msg = '';
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() { super.initState(); _future = withDelay(_fetch()); }

  void _refresh() {
    setState(() { _future = withDelay(_fetch()); });
  }

  Future<List<Map<String, dynamic>>> _fetch() async {
    final data = await db.from('todos').select()
        .eq('owner', widget.session['name']!)
        .order('is_done', ascending: true)
        .order('deadline', ascending: true, nullsFirst: false);
    return List<Map<String, dynamic>>.from(data);
  }

  Future<void> pickDate() async {
    final d = await showDatePicker(context: context,
        initialDate: deadline ?? DateTime.now(),
        firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (d != null) {
      setState(() { deadline = d; });
    }
  }

  Future<void> save() async {
    final title = titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() { msg = 'Введите текст дела!'; });
      return;
    }
    final row = {'owner': widget.session['name'], 'title': title,
        'deadline': deadline == null ? null : isoDate(deadline!)};
    try {
      if (editingId == null) { await db.from('todos').insert(row); }
      else { await db.from('todos').update(row).eq('id', editingId!); }
      cancelEdit(); _refresh();
    } catch (e) { setState(() => msg = 'Ошибка сохранения: $e'); }
  }

  void edit(Map<String, dynamic> t) => setState(() {
        editingId = t['id'];
        titleCtrl.text = t['title'];
        deadline = t['deadline'] == null ? null : DateTime.parse(t['deadline']);
      });

  void cancelEdit() => setState(() { editingId = null; titleCtrl.clear(); deadline = null; msg = ''; });

  Future<void> toggle(Map<String, dynamic> t) async {
    await db.from('todos').update({'is_done': !t['is_done']}).eq('id', t['id']);
    _refresh();
  }

  Future<void> remove(Map<String, dynamic> t) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
          title: const Text('Удалить?'), content: Text(t['title']),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Удалить')),
          ]));
    if (ok == true) { await db.from('todos').delete().eq('id', t['id']); _refresh(); }
  }

  Future<void> logout() async {
    await db.auth.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('manual_session');
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const AuthScreen()));
  }

  Color deadlineColor(DateTime? d, bool done) {
    if (d == null || done) return Colors.grey;
    final now = DateTime.now();
    final dd = DateTime(d.year, d.month, d.day);
    final tt = DateTime(now.year, now.month, now.day);
    if (dd.isBefore(tt)) return Colors.red;
    if (dd == tt) return Colors.orange;
    return Colors.grey;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.session['name']} (${widget.session['provider']})'),
        actions: [TextButton(onPressed: logout, child: const Text('Выйти'))],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(children: [
            Card(
              margin: const EdgeInsets.all(12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(editingId == null ? 'Новое дело' : 'Редактирование #$editingId',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  TextField(controller: titleCtrl,
                      decoration: const InputDecoration(labelText: 'Что нужно сделать?', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: Text(deadline == null ? 'Дедлайн не выбран' : 'Дедлайн: ${fmtDate(deadline!)}')),
                    OutlinedButton(onPressed: pickDate, child: const Text('Выбрать дату')),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: FilledButton(onPressed: save,
                        child: Text(editingId == null ? 'Добавить' : 'Сохранить'))),
                    if (editingId != null) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(onPressed: cancelEdit, child: const Text('Отмена')),
                    ],
                  ]),
                  if (msg.isNotEmpty)
                    Padding(padding: const EdgeInsets.only(top: 8),
                        child: Text(msg, style: const TextStyle(color: Colors.red))),
                ]),
              ),
            ),
            // ===== FUTUREBUILDER: gif пока грузится =====
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _future,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return loadingView('Обновляем данные…');
                    }
                  if (snap.hasError) {
                    return Center(child: Text('Ошибка: ${snap.error}',
                      style: const TextStyle(color: Colors.red)));
                  }
                  final tasks = snap.data ?? [];
                  if (tasks.isEmpty) { return const Center(child: Text('Пока пусто — добавьте первое дело!'));
                  }
                  return ListView.builder(
                    itemCount: tasks.length,
                    itemBuilder: (_, i) {
                      final t = tasks[i];
                      final done = t['is_done'] == true;
                      final d = t['deadline'] == null ? null : DateTime.parse(t['deadline']);
                      return Card(
                        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        child: ListTile(
                          // NAVIGATOR.push — экран деталей
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => TaskDetailScreen(task: t))),
                          leading: Checkbox(value: done, onChanged: (_) => toggle(t)),
                          title: Text(t['title'],
                              style: TextStyle(decoration: done ? TextDecoration.lineThrough : null)),
                          subtitle: Text(d == null ? 'без дедлайна' : 'до ${fmtDate(d)}',
                              style: TextStyle(color: deadlineColor(d, done))),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(icon: const Icon(Icons.edit, size: 20), onPressed: () => edit(t)),
                            IconButton(icon: const Icon(Icons.delete, size: 20, color: Colors.red),
                                onPressed: () => remove(t)),
                          ]),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

// второй экран для Navigator.push
class TaskDetailScreen extends StatelessWidget {
  final Map<String, dynamic> task;
  const TaskDetailScreen({super.key, required this.task});
  @override
  Widget build(BuildContext context) {
    final d = task['deadline'] == null ? null : DateTime.parse(task['deadline']);
    return Scaffold(
      appBar: AppBar(title: Text('Дело #${task['id']}')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(task['title'], style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 16),
          Text('Владелец: ${task['owner']}'),
          Text('Дедлайн: ${d == null ? 'не задан' : fmtDate(d)}'),
          Text('Статус: ${task['is_done'] == true ? 'выполнено ✅' : 'в работе ⏳'}'),
          const SizedBox(height: 24),
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Назад')),
        ]),
      ),
    );
  }
}
