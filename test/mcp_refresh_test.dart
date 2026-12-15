import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/mcp/mcp_client.dart';
import 'package:paradise/data/tool_center.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
      'overlapping refreshes share one request and publish one complete result',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final listStarted = Completer<void>();
    final releaseList = Completer<void>();
    var initializeCalls = 0;
    var listCalls = 0;
    final serving = server.forEach((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      final method = body['method'];
      if (method == 'initialize') initializeCalls++;
      if (method == 'tools/list') {
        listCalls++;
        if (!listStarted.isCompleted) listStarted.complete();
        await releaseList.future;
      }
      if (method == 'notifications/initialized') {
        request.response.statusCode = HttpStatus.accepted;
      } else {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'jsonrpc': '2.0',
          'id': body['id'],
          'result': method == 'tools/list'
              ? {
                  'tools': [
                    {
                      'name': 'lookup',
                      'description': 'look up data',
                      'inputSchema': {'type': 'object'},
                    },
                  ],
                }
              : <String, dynamic>{},
        }));
      }
      await request.response.close();
    });

    SharedPreferences.setMockInitialValues({});
    final center = ToolCenter.load(await SharedPreferences.getInstance());
    center.upsertServer(McpServerConfig(
      id: 'docs',
      name: 'Docs',
      url: 'http://${server.address.address}:${server.port}',
    ));

    final first = center.refreshMcp();
    await listStarted.future.timeout(const Duration(seconds: 2));
    final second = center.refreshMcp();
    expect(initializeCalls, 1);
    expect(listCalls, 1);
    center.upsertServer(McpServerConfig(
      id: 'docs',
      name: 'Docs Updated',
      url: 'http://${server.address.address}:${server.port}',
    ));
    releaseList.complete();
    await Future.wait([first, second]);
    unawaited(serving);

    expect(initializeCalls, 2,
        reason: 'a configuration change during refresh gets a fresh pass');
    expect(center.mcp.tools.map((tool) => tool.name), ['lookup']);
    expect(center.mcp.tools.single.serverName, 'Docs Updated');
    expect(center.mcp.errors, isEmpty);
  });
}
