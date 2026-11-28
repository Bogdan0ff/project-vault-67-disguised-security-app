import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/features/vault/viewmodel/vault_viewmodel.dart';
import 'package:video_player/video_player.dart';

class VideoPlayerScreen extends ConsumerStatefulWidget {
  final VaultFile file;
  const VideoPlayerScreen({super.key, required this.file});

  @override
  ConsumerState<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends ConsumerState<VideoPlayerScreen> {
  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _initializePlayer();
  }

  Future<void> _initializePlayer() async {
    try {
      final mediaManager = ref.read(vaultProvider.notifier).mediaManager;
      
      // Ensure server is running
      final baseUrl = await mediaManager.startServer();

      // Resolve stored path (may be relative or have a stale UUID) to absolute
      // before handing it to the local streaming server.
      final absolutePath = await mediaManager.resolveAbsolutePath(widget.file.path);
      final encodedPath = Uri.encodeComponent(absolutePath);
      final url = '$baseUrl/video/$encodedPath';
      
      _videoController = VideoPlayerController.networkUrl(Uri.parse(url));
      await _videoController!.initialize();
      
      _chewieController = ChewieController(
        videoPlayerController: _videoController!,
        autoPlay: true,
        looping: false,
        zoomAndPan: true,
        errorBuilder: (context, errorMessage) {
          return Center(
            child: Text(
              errorMessage, 
              style: const TextStyle(color: Colors.white),
            ),
          );
        },
      );
      
      setState(() {
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _isLoading = false;
        _errorMessage = e.toString();
      });
    }
  }

  @override
  void dispose() {
    _videoController?.dispose();
    _chewieController?.dispose();
    // We don't stop the server here because user might go back to gallery and seek another video.
    // Server lifecycle should be tied to Vault Session.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _errorMessage != null
                ? Center(child: Text('Error: $_errorMessage', style: const TextStyle(color: Colors.red)))
                : Chewie(controller: _chewieController!),
      ),
    );
  }
}
