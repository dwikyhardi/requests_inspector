import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';
import 'package:requests_inspector_plus/src/helpers/graphql_helper.dart';

void main() {
  group('GraphQLHelper', () {
    test('extracts query and operation name from multipart FormData', () {
      final formData = FormData.fromMap({
        'operations':
            '{"operationName":"UploadTransactionAttachment","variables":{"file":null,"transactionId":"10de1519"},"query":"mutation UploadTransactionAttachment(\$file: Upload!, \$transactionId: UUID!) {\\n  uploadTransactionAttachment(file: \$file, transactionId: \$transactionId) {\\n    status\\n  }\\n}"}',
        'map': '{"0":["variables.file"]}',
      });

      final info = GraphQLHelper.parse(formData);

      expect(info!.operationName, 'UploadTransactionAttachment');
      expect(info.query, contains('mutation UploadTransactionAttachment'));
      // Newlines should be decoded from the JSON escape sequences.
      expect(info.query, contains('\n'));
    });

    test('extracts from a JSON map body', () {
      final info = GraphQLHelper.parse({
        'operationName': 'GetUser',
        'query': 'query GetUser { user { id } }',
        'variables': {},
      });

      expect(info!.operationName, 'GetUser');
      expect(info.query, 'query GetUser { user { id } }');
    });

    test('extracts operation name from raw query string', () {
      final info = GraphQLHelper.parse('mutation DoThing { doThing { ok } }');

      expect(info!.operationName, 'DoThing');
    });

    test('decodes a JSON-encoded (quoted) query inside a map body', () {
      final info = GraphQLHelper.parse({
        'operationName': 'CurrentSession',
        // The query arrives double-encoded as a JSON string literal, carrying
        // surrounding quotes and escaped newlines.
        'query':
            '"query CurrentSession {\\n  currentSession {\\n    id\\n  }\\n}"',
      });

      expect(info!.query, startsWith('query CurrentSession'));
      expect(info.query.endsWith('"'), isFalse);
      expect(info.query, contains('\n'));
    });

    test('decodes a JSON-encoded (quoted) raw query string body', () {
      final info = GraphQLHelper.parse(
        '"query CurrentSession {\\n  currentSession {\\n    id\\n  }\\n}"',
      );

      expect(info!.query, startsWith('query CurrentSession'));
      expect(info.operationName, 'CurrentSession');
    });

    test('returns null for non-GraphQL bodies', () {
      expect(GraphQLHelper.parse(null), isNull);
      expect(GraphQLHelper.parse({'name': 'john'}), isNull);
      expect(GraphQLHelper.parse('just a plain string'), isNull);
    });

    test('leaves bodies alone that only look a little like GraphQL', () {
      for (final body in [
        'query=shoes&page=1',
        'query',
        'queryName { a }',
        'mutation of the week (new)',
        'fragments of text',
        '# ' * 5000,
      ]) {
        expect(GraphQLHelper.parse(body), isNull, reason: body);
        expect(GraphQLHelper.parse({'query': body}), isNull, reason: body);
      }
      expect(GraphQLHelper.parse({'query': 'shoes', 'page': 2}), isNull);
      expect(GraphQLHelper.parse('{"query":"shoes","page":2}'), isNull);
      expect(GraphQLHelper.parse({'query': '{"match":{}}'}), isNull);
    });

    test('knows every way a document can start', () {
      for (final (document, name) in [
        ('{ user { id } }', null),
        ('{...UserField}', null),
        ('query{user{id}}', null),
        (r'query($id: ID!) { user(id: $id) { id } }', null),
        ('query @cached { user }', null),
        ('query GetUser @cached { user }', 'GetUser'),
        (r'mutation Add($a: In = {b: 1}) { add(a: $a) }', 'Add'),
        ('\n# the user (all of it)\nquery GetUser { user }', 'GetUser'),
        ('fragment F on User { id }\nquery GetUser { ...F }', 'GetUser'),
      ]) {
        final info = GraphQLHelper.parse({'query': document});
        expect(info?.query, document);
        expect(info!.operationName, name, reason: document);
      }
    });

    test('takes no operation name from the fields', () {
      for (final document in [
        'query { subscription plan }',
        'query { a(b: "query c") # mutation d\n }',
      ]) {
        final info = GraphQLHelper.parse(document);
        expect(info!.operationName, isNull, reason: document);
      }
    });

    test('RequestDetails uses GraphQL operation name as fallback', () {
      final formData = FormData.fromMap({
        'operations':
            '{"operationName":"UploadTransactionAttachment","variables":{},"query":"mutation UploadTransactionAttachment { ok }"}',
      });

      final request = RequestDetails(
        requestMethod: RequestMethod.POST,
        url: 'https://api.example.com/graphql',
        requestBody: formData,
      );

      expect(request.requestName, 'UploadTransactionAttachment');
    });
  });
}
