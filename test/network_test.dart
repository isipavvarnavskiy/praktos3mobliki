import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/main.dart';

class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.body, {this.statusCode = 200});

  final Object body;
  final int statusCode;
  RequestOptions? lastRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastRequest = options;
    return ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late ApiKeyStore key;
  late FakeAdapter adapter;
  late Dio dio;
  late QuotesService service;

  setUp(() {
    key = ApiKeyStore()..value = 'test-key';
    adapter = FakeAdapter([
      {
        'quote': 'Knowledge is power.',
        'author': 'Francis Bacon',
        'work': 'Meditationes Sacrae',
        'categories': ['wisdom'],
      },
    ]);
    dio = Dio(BaseOptions(baseUrl: 'https://api.api-ninjas.com'))
      ..httpClientAdapter = adapter
      ..interceptors.add(ApiKeyInterceptor(key));
    service = QuotesService(dio);
  });

  tearDown(() => dio.close(force: true));

  test('случайная цитата запрашивается с ключом и категорией', () async {
    final quote = await service.load(category: 'wisdom');

    expect(adapter.lastRequest!.method, 'GET');
    expect(adapter.lastRequest!.path, '/v2/randomquotes');
    expect(adapter.lastRequest!.queryParameters['categories'], 'wisdom');
    expect(adapter.lastRequest!.headers['X-Api-Key'], 'test-key');
    expect(quote, isNotNull);
    expect(quote!.text, 'Knowledge is power.');
    expect(quote.author, 'Francis Bacon');
    expect(quote.source, 'Meditationes Sacrae');
  });

  test(
    'перехватчик использует актуальный ключ для следующего запроса',
    () async {
      await service.load();
      expect(adapter.lastRequest!.headers['X-Api-Key'], 'test-key');

      key.value = 'new-test-key';
      await service.load();
      expect(adapter.lastRequest!.headers['X-Api-Key'], 'new-test-key');
    },
  );

  test('цитата дня запрашивается через отдельный endpoint', () async {
    final quote = await service.load(daily: true);

    expect(adapter.lastRequest!.path, '/v2/quoteoftheday');
    expect(adapter.lastRequest!.queryParameters, isEmpty);
    expect(quote!.text, 'Knowledge is power.');
  });

  test('пустой ответ возвращает null', () async {
    adapter = FakeAdapter([]);
    dio.httpClientAdapter = adapter;

    expect(await service.load(), isNull);
  });

  test('ответ с неверным форматом отклоняется', () async {
    adapter = FakeAdapter({'message': 'unexpected response'});
    dio.httpClientAdapter = adapter;

    await expectLater(service.load(), throwsA(isA<FormatException>()));
  });

  test('ошибка API передаётся вызывающему коду', () async {
    adapter = FakeAdapter({'error': 'Invalid API Key.'}, statusCode: 400);
    dio.httpClientAdapter = adapter;

    await expectLater(
      service.load(),
      throwsA(
        isA<DioException>().having(
          (error) => error.response?.statusCode,
          'status code',
          400,
        ),
      ),
    );
  });

  testWidgets('экран получает цитату и возвращает к заметкам', (tester) async {
    await services.reset();
    addTearDown(services.reset);
    key.value = '';
    services.registerSingleton<ApiKeyStore>(key);
    services.registerSingleton<Dio>(dio);
    services.registerSingleton<QuotesService>(service);

    await tester.pumpWidget(const NotesApp());
    await tester.enterText(find.byType(TextFormField), 'Моя заметка');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Цитаты из сети'));
    await tester.pumpAndSettle();

    final randomButton = find.text('Случайная цитата');
    await tester.ensureVisible(randomButton);
    await tester.pumpAndSettle();
    await tester.tap(randomButton);
    await tester.pumpAndSettle();
    expect(
      find.text('Введите API-ключ, чтобы получить цитату.'),
      findsOneWidget,
    );
    expect(adapter.lastRequest, isNull);

    final keyField = find.byKey(const ValueKey('api-key'));
    await tester.ensureVisible(keyField);
    await tester.pumpAndSettle();
    await tester.enterText(keyField, 'test-key');
    await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Мудрость').last);
    await tester.pumpAndSettle();
    final authorField = find.byKey(const ValueKey('author'));
    await tester.ensureVisible(authorField);
    await tester.pumpAndSettle();
    await tester.enterText(authorField, 'Bacon');
    await tester.ensureVisible(randomButton);
    await tester.pumpAndSettle();
    await tester.tap(randomButton);
    await tester.pumpAndSettle();

    expect(adapter.lastRequest!.headers['X-Api-Key'], 'test-key');
    expect(adapter.lastRequest!.path, '/v2/randomquotes');
    expect(adapter.lastRequest!.queryParameters['categories'], 'wisdom');
    expect(adapter.lastRequest!.queryParameters['author'], 'Bacon');
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      'Knowledge is power.',
    );
    expect(find.text('Francis Bacon — Meditationes Sacrae'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Моя заметка'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
