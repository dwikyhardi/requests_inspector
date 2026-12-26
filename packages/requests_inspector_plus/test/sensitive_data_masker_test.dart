import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';

void main() {
  group('SensitiveDataMasker', () {
    test('masks matching top-level keys (case-insensitive)', () {
      final masker = SensitiveDataMasker(maskedKeys: {'authorization'});

      final masked = masker.mask({
        'Authorization': 'Bearer secret-token',
        'Accept': 'application/json',
      });

      expect(masked['Authorization'], '***');
      expect(masked['Accept'], 'application/json');
    });

    test('masks nested keys inside maps and lists', () {
      final masker = SensitiveDataMasker(maskedKeys: {'password', 'token'});

      final masked = masker.mask({
        'data': {
          'user': {'name': 'john', 'password': 'p4ss'},
          'sessions': [
            {'id': 1, 'token': 'aaa'},
            {'id': 2, 'token': 'bbb'},
          ],
        },
      });

      expect(masked['data']['user']['name'], 'john');
      expect(masked['data']['user']['password'], '***');
      expect(masked['data']['sessions'][0]['token'], '***');
      expect(masked['data']['sessions'][1]['token'], '***');
      expect(masked['data']['sessions'][0]['id'], 1);
    });

    test('replaces the whole value when a collection-valued key matches', () {
      final masker = SensitiveDataMasker(maskedKeys: {'secret'});

      final masked = masker.mask({
        'secret': {'a': 1, 'b': 2},
      });

      expect(masked['secret'], '***');
    });

    test('masks secrets embedded in a JSON string value', () {
      final masker = SensitiveDataMasker(maskedKeys: {'new_mobile'});

      final masked = masker.mask({
        'metadata': '{"rt":"002","new_mobile":"+62851"}',
      });

      final decoded = jsonDecode(masked['metadata']) as Map<String, dynamic>;
      expect(decoded['rt'], '002');
      expect(decoded['new_mobile'], '***');
    });

    test('does not mutate the original data', () {
      final masker = SensitiveDataMasker(maskedKeys: {'token'});
      final original = {
        'token': 'real-token',
        'nested': {'token': 'real-nested'},
      };

      masker.mask(original);

      expect(original['token'], 'real-token');
      expect((original['nested'] as Map)['token'], 'real-nested');
    });

    test('uses a custom maskValueBuilder when provided', () {
      final masker = SensitiveDataMasker(
        maskedKeys: {'token'},
        maskValueBuilder: (key, value) => '<redacted $key>',
      );

      final masked = masker.mask({'token': 'abc'});

      expect(masked['token'], '<redacted token>');
    });

    group('in a JSON text', () {
      test('keeps everything it does not mask as it was written', () {
        const text =
            '{ "id":123456789012345678901234, "a":1.0,\n "b":"\\u0041"}';
        expect(SensitiveDataMasker().mask(text), text);
        expect(
          SensitiveDataMasker().mask(
            '[{"Token" : {"a":["}",2]} , "id":123456789012345678901234}, 1.10,'
            ' {"pin":-1.5e3}, {"pass":"a\\"}"}]',
          ),
          '[{"Token" : "***" , "id":123456789012345678901234}, 1.10,'
          ' {"pin":"***"}, {"pass":"***"}]',
        );
      });

      test('finds every secret, however it is written', () {
        for (final (text, masked) in [
          ('{"token":"real","token":"***"}', '{"token":"***","token":"***"}'),
          ('{"a":{"token":"real"},"a":1}', '{"a":{"token":"***"},"a":1}'),
          (r'{"\u0074oken":"real"}', r'{"\u0074oken":"***"}'),
          ('{"user[pin]":"real"}', '{"user[pin]":"***"}'),
          (
            r'{"a":"{\"token\":\"real\",\"n\":1.0}"}',
            r'{"a":"{\"token\":\"***\",\"n\":1.0}"}',
          ),
          (r'["[{\"pin\":1}]"]', r'["[{\"pin\":\"***\"}]"]'),
          ('{"token":[],"b":"token"}', '{"token":"***","b":"token"}'),
        ]) {
          expect(SensitiveDataMasker().mask(text), masked);
        }
      });

      test('gives a custom builder the decoded value', () {
        final values = <dynamic>[];
        final masker = SensitiveDataMasker(
          maskedKeys: {'pin'},
          maskValueBuilder: (_, value) {
            values.add(value);
            return {'was': value};
          },
        );
        expect(
          masker.mask('{"pin":12,"x":{"pin":["a"]}}'),
          '{"pin":{"was":12},"x":{"pin":{"was":["a"]}}}',
        );
        expect(values, [
          12,
          ['a'],
        ]);
      });
    });

    test('masks a copy of FormData and leaves the original alone', () {
      final masker = SensitiveDataMasker(maskedKeys: {'token', 'password'});
      final formData = FormData.fromMap({
        'token': 'abc',
        'user': {'password': 'nested', 'name': 'ada'},
        'tags': ['a', 'b'],
        'meta': '{"token":"in json"}',
        'photo': MultipartFile.fromBytes([1, 2], filename: 'a.png'),
        'user[token]': MultipartFile.fromBytes([3], filename: 'secret.key'),
      });
      List<(String, String)> fieldsOf(FormData data) => [
        for (final field in data.fields) (field.key, field.value),
      ];
      final before = fieldsOf(formData);

      final masked = masker.mask(formData) as FormData;

      expect(fieldsOf(masked), [
        ('token', '***'),
        ('user[password]', '***'),
        ('user[name]', 'ada'),
        ('tags', 'a'),
        ('tags', 'b'),
        ('meta', '{"token":"***"}'),
        ('user[token]', '***'),
      ]);
      expect(masked.files.single.value.filename, 'a.png');
      expect(fieldsOf(formData), before);
      expect(formData.files, hasLength(2));
      expect(formData.isFinalized, isFalse);
    });

    test('masks the parts of a nested name', () {
      expect(
        SensitiveDataMasker().mask({
          'user[token]': 'a',
          'Password[]': 'b',
          'user[tokens]': 'c',
          'pinned': 'd',
        }),
        {
          'user[token]': '***',
          'Password[]': '***',
          'user[tokens]': 'c',
          'pinned': 'd',
        },
      );
    });

    test('gives a custom builder the part of a nested name that matched', () {
      final masker = SensitiveDataMasker(
        maskedKeys: {'card'},
        maskValueBuilder: (key, value) => key == 'Card' ? '#' : value,
      );
      expect(masker.mask({'user[Card]': 'secret'}), {'user[Card]': '#'});
    });

    test('masks what an object becomes as JSON', () {
      final masker = SensitiveDataMasker();
      final login = _Login('ada', 'hunter2');
      const masked = {'user': 'ada', 'password': '***'};

      expect(masker.mask(login), masked);
      expect(masker.mask({'login': login}), {'login': masked});
      expect(masker.mask({login}), [masked]);
      expect(login.password, 'hunter2');
    });

    test('masks the headers object of Dio', () {
      final headers = Headers.fromMap({
        'set-cookie': ['a', 'b'],
        'etag': ['1'],
      });

      expect(SensitiveDataMasker().mask(headers), {
        'set-cookie': '***',
        'etag': ['1'],
      });
      expect(headers['set-cookie'], ['a', 'b']);
    });

    test('leaves bytes and other types alone', () {
      for (final value in [
        Uint8List.fromList([1, 2]),
        DateTime(2026),
        const Stream<List<int>>.empty(),
      ]) {
        expect(SensitiveDataMasker().mask(value), same(value));
      }
    });

    test('masks the proxy credentials by default', () {
      expect(SensitiveDataMasker().mask({'Proxy-Authorization': 'Basic x'}), {
        'Proxy-Authorization': '***',
      });
    });

    test('disabled masker (empty keys) returns data unchanged', () {
      final masker = SensitiveDataMasker(maskedKeys: <String>{});
      final data = {'token': 'abc'};

      final masked = masker.mask(data);

      expect(identical(masked, data), isTrue);
      expect(masker.isEnabled, isFalse);
    });
  });
}

class _Login {
  _Login(this.user, this.password);

  final String user;
  final String password;

  Map<String, dynamic> toJson() => {'user': user, 'password': password};
}
