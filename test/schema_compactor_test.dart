import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/conversation/schema_compactor.dart';

void main() {
  test('a schema inside the byte budget is returned untouched', () {
    final schema = <String, dynamic>{
      'type': 'object',
      'properties': {
        'query': {'type': 'string', 'description': 'what to look for'}
      },
      'required': ['query'],
    };
    expect(compactToolSchema(schema), same(schema));
  });

  test('the four compaction passes run on an oversized schema', () {
    final schema = <String, dynamic>{
      'type': 'object',
      'description': 'root description',
      'properties': {
        'title': {'type': 'string', 'description': 'x' * 6000},
        'body': {r'$ref': r'#/$defs/Block'},
        'choice': {
          'description': 'pick one',
          'anyOf': [
            {'type': 'string'},
            {'type': 'integer'},
          ],
        },
      },
      r'$defs': {
        'Block': {
          'type': 'object',
          'description': 'block description',
          'properties': {
            'kind': {'type': 'string', 'description': 'kind'},
            'deep': {
              'type': 'object',
              'properties': {
                'child': {
                  'type': 'object',
                  'properties': {
                    'leaf': {
                      'type': 'object',
                      'properties': {
                        'x': {'type': 'string'}
                      }
                    }
                  }
                }
              }
            }
          },
        }
      },
    };
    expect(utf8.encode(jsonEncode(schema)).length, greaterThan(5000));

    final compacted = compactToolSchema(schema);
    expect(jsonEncode(compacted), isNot(contains('description')));
    expect(compacted.containsKey(r'$defs'), isFalse);
    final properties = compacted['properties'] as Map<String, dynamic>;
    final body = properties['body'] as Map<String, dynamic>;
    expect(body['type'], 'object');
    expect(body['properties'], isA<Map>());
    expect((body['properties'] as Map)['kind'], {'type': 'string'});
    // the deep object sat at depth four after the ref was inlined
    expect((body['properties'] as Map)['deep'], <String, dynamic>{});
    // anyOf/oneOf/allOf are folded away wholesale
    expect(properties['choice'], <String, dynamic>{});
    // and a ref without its defs no longer points anywhere
    expect(jsonEncode(compacted), isNot(contains(r'$ref')));
  });
}
