import 'package:flutter_test/flutter_test.dart';
import 'package:requests_inspector_plus/src/helpers/graphql_document.dart';

void main() {
  group('flattenGraphql', () {
    test('keeps the operation header and nested field blocks', () {
      const query = '''
query CurrentSession {
  currentSession {
    pk
    id
    device {
      id
      deviceName
    }
    user {
      ...UserField
    }
  }
}''';

      final lines = flattenGraphql(query).split('\n');

      expect(lines, contains('query CurrentSession {'));
      expect(lines, contains('currentSession {'));
      expect(lines, contains('device {'));
      expect(lines, contains('user {'));
      // Scalar fields stay as standalone leaves.
      expect(lines, contains('pk'));
      expect(lines, contains('id'));
      expect(lines, contains('deviceName'));
      // Fragment spreads are leaves, not blocks.
      expect(lines, contains('...UserField'));
      final opens = lines.where((l) => l.endsWith('{')).length;
      final closes = lines.where((l) => l == '}').length;
      expect(opens, closes);
    });

    test('keeps a top-level fragment definition header', () {
      const query = '''
fragment UserField on UserType {
  id
  organization {
    id
    pk
  }
}''';

      final lines = flattenGraphql(query).split('\n');

      expect(lines, contains('fragment UserField on UserType {'));
      expect(lines, contains('organization {'));
      expect(lines, contains('id'));
    });

    test('keeps a field arguments list on the block header', () {
      const query = '''
mutation UploadTransactionAttachment(\$file: Upload!, \$transactionId: UUID!) {
  uploadTransactionAttachment(file: \$file, transactionId: \$transactionId) {
    status
  }
}''';

      final lines = flattenGraphql(query).split('\n');

      expect(
        lines,
        contains(
          'mutation UploadTransactionAttachment(\$file: Upload!, \$transactionId: UUID!) {',
        ),
      );
      expect(
        lines,
        contains(
          'uploadTransactionAttachment(file: \$file, transactionId: \$transactionId) {',
        ),
      );
      expect(lines, contains('status'));
    });

    test('handles an inline fragment (... on Type) as a block header', () {
      const query = '''
query Node {
  node {
    ... on User {
      id
    }
  }
}''';

      final lines = flattenGraphql(query).split('\n');

      expect(lines, contains('... on User {'));
      expect(lines, contains('id'));
    });

    test('leaves comments out', () {
      expect(
        flattenGraphql(
          'query { # returns {x}\n user( # one ) "\n id: 1) { id # } the "id\n } }',
        ).split('\n').map((line) => line.trim()),
        ['query {', 'user(', 'id: 1) {', 'id', '}', '}'],
      );
    });

    test('keeps an alias, arguments and directives with their field', () {
      expect(
        flattenGraphql(r'''
query Q @live {
  me: user (id: 1) @include(if: $x) { id }
  old : name @skip(if: $x)
  ... on User @include(if: $x) { a }
  ... @include(if: $x) { b }
  ...F @defer
  c
}''').split('\n'),
        [
          'query Q @live {',
          r'me: user(id: 1) @include(if: $x) {',
          'id',
          '}',
          r'old: name @skip(if: $x)',
          r'... on User @include(if: $x) {',
          'a',
          '}',
          r'... @include(if: $x) {',
          'b',
          '}',
          '...F @defer',
          'c',
          '}',
        ],
      );
    });

    test('reads a long text, and a text without an end', () {
      final long = 'a' * 5000000;
      for (final text in ['"$long"', '"""$long"""']) {
        expect(flattenGraphql('{ s(q: $text) }'), '{\ns(q: $text)\n}');
      }
      final watch = Stopwatch()..start();
      final open = r'a\"' * 50000;
      expect(flattenGraphql('{ s(q: "$open'), '{\ns(q: "$open\n}');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('ignores brackets and # in the texts of arguments', () {
      for (final text in [
        '"a) b"',
        '"a(b"',
        r'"\") #"',
        '""" a) "b" ( """',
        r'"""\""") """',
        '""',
      ]) {
        expect(
          flattenGraphql('query { s(q: $text) { id } other { id } }')
              .split('\n'),
          ['query {', 's(q: $text) {', 'id', '}', 'other {', 'id', '}', '}'],
        );
      }
    });

    test('returns empty string for an empty document', () {
      expect(flattenGraphql(''), '');
    });
  });
}
