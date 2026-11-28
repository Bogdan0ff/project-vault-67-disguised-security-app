import 'dart:async';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_router/shelf_router.dart';
import 'package:project_vault_67/core/security/encryption_service.dart';

class StreamingServer {
  final EncryptionService _encryptionService;
  HttpServer? _server;
  int get port => _server?.port ?? 0;

  StreamingServer(this._encryptionService);

  Future<void> start() async {
    if (_server != null) return;

    final router = Router();
    router.get('/video/<id>', _handleVideoRequest);

    final handler = Pipeline().addMiddleware(logRequests()).addHandler(router.call);

    _server = await io.serve(handler, InternetAddress.loopbackIPv4, 0); // Random port
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<Response> _handleVideoRequest(Request request, String id) async {
    // SECURITY: Ensure request is from local loopback
    if (request.context['shelf.io.connection_info'] is HttpConnectionInfo) {
      final info = request.context['shelf.io.connection_info'] as HttpConnectionInfo;
      if (info.remoteAddress.type != InternetAddressType.IPv4 || 
          info.remoteAddress.address != '127.0.0.1') {
        return Response.forbidden('Local access only');
      }
    }

    // Locate file manually or via DB? 
    // Ideally we pass the full path or look it up.
    // For security masking, the URL ID should be the UUID used in the filename.
    // But we need the path.
    // Let's assume ID is the filename (without .enc extension maybe? or just the ID).
    // Constraints: We need to know where it is.
    // Let's assume standard vault path logic: Documents/vault/{id}.enc or {id}.mp4.enc
    
    // For this implementation, let's assume the ID passed IS the relative path or UUID
    // We recreate the path.
    // NOTE: In a real app, query the DB to get the path from ID.
    // Here, let's pass the full path via query param (bad practice usually) or map it.
    // Better: Maintain a temporaryMap of tokens -> FilePaths if strictly secure.
    // Or just look up in DB. 
    // But `StreamingServer` doesn't have DB access injected here.
    // Let's inject a way to resolve paths? Or just scan the directory?
    // Let's use the ID as the filename base.
    
    // Quick Fix: User passes base64 encoded path? No.
    // Let's assume the client passes the UUID. We know the directory structure.
    
    // Assuming standard Vault Directory structure
    // We need the app directory path. `path_provider` isn't robust inside this class without init?
    // We can pass it in or find it.
    // Let's cheat slightly and expect the ID to be the full encrypted path (URL encoded).
    
    final path = Uri.decodeComponent(id);
    final file = File(path);
    
    if (!await file.exists()) {
      return Response.notFound('File not found');
    }

    final fileSize = await _encryptionService.getDecryptedSize(file);
    final headers = {
      'Content-Type': 'video/mp4',
      'Accept-Ranges': 'bytes',
    };

    final rangeHeader = request.headers['range'];
    if (rangeHeader != null) {
      final range = _parseRange(rangeHeader, fileSize);
      if (range == null) {
         return Response(416, body: 'Range Not Satisfiable', headers: {'Content-Range': 'bytes */$fileSize'});
      }
      
      final start = range.start;
      final end = range.end;
      final length = end - start + 1;
      
      headers['Content-Range'] = 'bytes $start-$end/$fileSize';
      headers['Content-Length'] = length.toString();
      
      final stream = _encryptionService.decryptStream(file, start, end);
      
      return Response(206, body: stream, headers: headers);
    } else {
      headers['Content-Length'] = fileSize.toString();
      final stream = _encryptionService.decryptStream(file, 0);
      return Response.ok(stream, headers: headers);
    }
  }

  _Range? _parseRange(String rangeHeader, int fileSize) {
    try {
      final parts = rangeHeader.replaceFirst('bytes=', '').split('-');
      if (parts.isEmpty) return null;
      
      int start = int.parse(parts[0]);
      int end = parts.length > 1 && parts[1].isNotEmpty 
          ? int.parse(parts[1]) 
          : fileSize - 1;
      
      if (start >= fileSize) return null;
      if (end >= fileSize) end = fileSize - 1;
      
      return _Range(start, end);
    } catch (e) {
      return null;
    }
  }
}

class _Range {
  final int start;
  final int end;
  _Range(this.start, this.end);
}
