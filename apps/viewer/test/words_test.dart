import 'package:flutter_test/flutter_test.dart';
import 'package:viewer/src/model.dart';
import 'package:viewer/src/words.dart';

Entry entry(
  String method,
  String path, {
  String name = '',
  String? operation,
  int? status = 200,
  int duration = 100,
  bool hasErrors = false,
  List<String> labels = const [],
}) => Entry({
  'id': 1,
  'source': 'a',
  'method': method,
  'url': 'https://api.example$path',
  'query': '',
  'name': name,
  'operation': operation,
  'status': status,
  'duration': duration,
  'sentAt': 0,
  'requestSize': 0,
  'responseSize': 0,
  'viewOnly': null,
  'hasErrors': hasErrors,
  'labels': labels,
  'cut': <String>[],
  'againOf': null,
});

void main() {
  group('the name of a request', () {
    test('comes from the method and the path', () {
      for (final (method, path, name) in [
        ('GET', '/v1/cakes', 'Load cakes'),
        ('GET', '/api/v2/promo-banner', 'Load promo banner'),
        ('GET', '/cakes/12', 'Load cake 12'),
        ('GET', '/users/12/orders', 'Load user orders'),
        ('GET', '/orders/5/items', 'Load order items'),
        ('GET', '/orderHistory', 'Load order history'),
        ('GET', '/categories/7', 'Load category 7'),
        ('GET', '/order-statuses/3', 'Load order status 3'),
        ('GET', '/auth/logout', 'Auth logout'),
        ('GET', '/v1.2/news', 'Load news'),
        ('PATCH', '/v1/basket-items/3', 'Update basket item 3'),
        ('PUT', '/profile', 'Update profile'),
        ('DELETE', '/v1/basket-items/1', 'Delete basket item 1'),
        ('DELETE', '/addresses/9', 'Delete address 9'),
        ('POST', '/v1/orders', 'Create order'),
        ('POST', '/basket_items', 'Create basket item'),
        ('POST', '/login', 'Login'),
        ('POST', '/auth/login', 'Auth login'),
        ('POST', '/orders/5/cancel', 'Order cancel'),
        ('POST', '/orders/search', 'Order search'),
        // A long id says nothing.
        ('GET', '/orders/3f2a91c0-aaaa-4bbb-8ccc-0123456789ab', 'Load order'),
      ]) {
        expect(nameOf(entry(method, path)), name, reason: '$method $path');
      }
    });

    test('is the method and the path when a guess is unsure', () {
      for (final (method, path) in [
        ('GET', '/'),
        ('GET', '/v1'),
        ('GET', '/a/b'),
        ('GET', '/x9f/cakes'),
        ('GET', '/12'),
        ('OPTIONS', '/cakes'),
      ]) {
        expect(nameOf(entry(method, path)), '$method $path');
      }
    });

    test('is the one of the app, then the GraphQL operation', () {
      expect(nameOf(entry('GET', '/a', name: 'Cake photo')), 'Cake photo');
      expect(
        nameOf(entry('POST', '/graphql', operation: 'GetUserProfile')),
        'Get user profile',
      );
      expect(
        nameOf(entry('POST', '/graphql', operation: 'orderByIDQuery')),
        'Order by ID',
      );
      expect(
        nameOf(entry('POST', '/graphql', operation: '')),
        'GraphQL request',
      );
    });
  });

  test('a request belongs to an area of the app', () {
    expect(areaOf(entry('GET', '/api/v1/pickup-times/3')), 'Pickup times');
    expect(
      areaOf(entry('POST', '/graphql', operation: 'GetProfile')),
      'Profile',
    );
    expect(areaOf(entry('GET', '/')), 'api.example');
  });

  group('the result in words', () {
    String result({
      int? status = 200,
      int duration = 100,
      bool hasErrors = false,
      List<String> labels = const [],
    }) => Result.of(
      entry(
        'GET',
        '/a',
        status: status,
        duration: duration,
        hasErrors: hasErrors,
        labels: labels,
      ),
    ).text;

    test('follows the status', () {
      for (final (status, text) in [
        (200, 'Worked'),
        (204, 'Worked'),
        (302, 'Moved'),
        (304, 'No change'),
        (401, 'Not signed in'),
        (403, 'Not allowed'),
        (404, 'Not found'),
        (418, 'Refused'),
        (429, 'Too many tries'),
        (500, 'Server problem'),
        (0, 'No connection'),
        (null, 'No answer'),
      ]) {
        expect(result(status: status), text, reason: '$status');
      }
    });

    test('is slow from two seconds, but a problem comes first', () {
      expect(result(duration: 1999), 'Worked');
      expect(result(duration: 2000), 'Slow');
      expect(result(duration: 2000, status: 500), 'Server problem');
    });

    test('a GraphQL answer with errors did not work, although it is 200', () {
      expect(result(hasErrors: true), 'Had errors');
    });

    test('says what the person changed', () {
      final faked = Result.of(
        entry('GET', '/a', status: 500, labels: ['Slowed', 'Faked']),
      );
      expect(faked.text, 'Faked by you');
      expect(faked.kind, Kind.changed);
      expect(faked.details, 'Slowed and faked by you');
      expect(
        Result.of(entry('GET', '/a', labels: ['Redirected to http://b:1']))
            .details,
        'Redirected by you',
      );
    });
  });

  test('field names become words, others stay as they are', () {
    for (final (field, label) in [
      ('pickup_time', 'Pickup time'),
      ('createdAt', 'Created at'),
      ('imageURL', 'Image URL'),
      ('id', 'ID'),
      ('line2', 'Line2'),
      ('a b', 'a b'),
      ('3f2a', '3f2a'),
      ('größe', 'größe'),
    ]) {
      expect(labelOf(field), label, reason: field);
    }
  });
}
