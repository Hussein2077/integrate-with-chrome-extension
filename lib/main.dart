import 'dart:async';
import 'package:flutter/material.dart';
import 'dart:html' as html;
import 'dart:js' as js;
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart'; // Add this import for sha256

void main() {
  runApp(MyApp());
}

class MyApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ERP Extension Demo',
      home: ERPExtensionDemo(),
    );
  }
}

/// Enhanced ERP Extension Service with better error handling and retry logic
class ERPExtensionService {
  static ERPExtensionService? _instance;
  static ERPExtensionService get instance => _instance ??= ERPExtensionService._();
  ERPExtensionService._();

  // State management
  bool _isExtensionAvailable = false;
  bool _isInitializing = false;
  String? _clientId;
  String? _computerName;
  Map<String, dynamic>? _systemInfo;
  DateTime? _lastUpdate;

  // Configuration
  static const int _apiTimeoutSeconds = 10;
  static const int _maxRetryAttempts = 3;
  static const Duration _retryDelay = Duration(seconds: 2);

  // Events
  final StreamController<bool> _availabilityController = StreamController<bool>.broadcast();
  Stream<bool> get onAvailabilityChanged => _availabilityController.stream;

  /// Initialize the extension service with retry logic
  Future<bool> initialize() async {
    if (_isInitializing) {
      if (kDebugMode) print('🔄 Initialization already in progress...');
      return _isExtensionAvailable;
    }

    _isInitializing = true;

    try {
      for (int attempt = 1; attempt <= _maxRetryAttempts; attempt++) {
        if (kDebugMode) print('🔌 Initialization attempt $attempt/$_maxRetryAttempts');

        try {
          // Wait for the API to be ready
          await _waitForAPI();

          // Test extension availability
          final isAvailable = await _testExtensionAvailability();

          if (isAvailable) {
            // Get client information
            final response = await _callExtensionAPI('getClientId');

            if (response != null && response['success'] == true) {
              final data = response;

              _clientId = data['clientId'];
              _computerName = data['computerName'];
              _systemInfo = data['systemInfo'];
              _lastUpdate = DateTime.now();
              _isExtensionAvailable = true;

              if (kDebugMode) {
                print('✅ ERP Extension initialized successfully');
                print('💻 Client ID: $_clientId');
                print('🖥️ Computer Name: $_computerName');
                print('📊 System Info: ${_systemInfo?.keys.join(', ')}');
              }

              _availabilityController.add(true);
              return true;
            }
          }
        } catch (e) {
          if (kDebugMode) {
            print('❌ Initialization attempt $attempt failed: $e');
          }

          if (attempt < _maxRetryAttempts) {
            await Future.delayed(_retryDelay);
          }
        }
      }

      // All attempts failed - use fallback
      if (kDebugMode) print('⚠️ Extension unavailable, using fallback mode');
      _isExtensionAvailable = false;
      _availabilityController.add(false);
      return false;

    } finally {
      _isInitializing = false;
    }
  }

  /// Wait for the extension API to be available
  Future<void> _waitForAPI() async {
    final completer = Completer<void>();

    // Check if API is already available
    if (js.context.hasProperty('ERPClientAPI')) {
      completer.complete();
      return completer.future;
    }

    // Listen for the ready event
    final subscription = html.window.addEventListener('erpClientAPIReady', (event) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    });

    // Timeout
    Timer(Duration(seconds: _apiTimeoutSeconds), () {
      if (!completer.isCompleted) {
        completer.completeError('Extension API not available within timeout');
      }
    });

    return completer.future;
  }

  /// Test if extension is available with a simple ping
  Future<bool> _testExtensionAvailability() async {
    try {
      if (!js.context.hasProperty('ERPClientAPI')) {
        return false;
      }

      final api = js.context['ERPClientAPI'];
      final promise = api.callMethod('isAvailable');
      final result = await _promiseToFuture(promise);

      return result == true;
    } catch (e) {
      if (kDebugMode) print('Extension availability test failed: $e');
      return false;
    }
  }

  /// Call extension API method with enhanced error handling
  Future<Map<String, dynamic>?> _callExtensionAPI(String method, [Map<String, dynamic>? payload]) async {
    try {
      if (!js.context.hasProperty('ERPClientAPI')) {
        throw Exception('Extension API not available');
      }

      final api = js.context['ERPClientAPI'];
      final promise = payload != null
          ? api.callMethod(method, [js.JsObject.jsify(payload)])
          : api.callMethod(method);

      // Convert JS Promise to Dart Future with timeout
      final result = await _promiseToFuture(promise).timeout(
          Duration(seconds: _apiTimeoutSeconds),
          onTimeout: () => throw TimeoutException('API call timeout', Duration(seconds: _apiTimeoutSeconds))
      );

      if (result is Map) {
        return Map<String, dynamic>.from(result);
      } else {
        return {'success': true, 'result': result};
      }
    } catch (e) {
      if (kDebugMode) {
        print('❌ Extension API call failed [$method]: $e');
      }
      return null;
    }
  }

  /// Convert JavaScript Promise to Dart Future
  Future<dynamic> _promiseToFuture(dynamic jsPromise) {
    final completer = Completer<dynamic>();

    final thenCallback = js.allowInterop((result) {
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    });

    final catchCallback = js.allowInterop((error) {
      if (!completer.isCompleted) {
        completer.completeError(error?.toString() ?? 'Unknown JS error');
      }
    });

    try {
      jsPromise.callMethod('then', [thenCallback]).callMethod('catch', [catchCallback]);
    } catch (e) {
      if (!completer.isCompleted) {
        completer.completeError('Promise handling error: $e');
      }
    }

    return completer.future;
  }

  /// Get client ID (with automatic fallback)
  Future<String> getClientId() async {
    if (!_isExtensionAvailable || _clientId == null) {
      return await _getFallbackClientId();
    }

    return _clientId!;
  }

  /// Get computer name (with automatic fallback)
  Future<String> getComputerName() async {
    if (!_isExtensionAvailable || _computerName == null) {
      return _getFallbackComputerName();
    }

    return _computerName!;
  }

  /// Get system information (with automatic fallback)
  Future<Map<String, dynamic>> getSystemInfo() async {
    if (!_isExtensionAvailable || _systemInfo == null) {
      return _getFallbackSystemInfo();
    }

    return _systemInfo!;
  }

  /// Refresh client information from extension
  Future<bool> refresh() async {
    if (!_isExtensionAvailable) {
      return false;
    }

    try {
      final response = await _callExtensionAPI('refreshClientId');

      if (response != null && response['success'] == true) {
        _clientId = response['clientId'];
        _computerName = response['computerName'];
        _systemInfo = response['systemInfo'];
        _lastUpdate = DateTime.now();

        if (kDebugMode) print('✅ Client information refreshed');
        return true;
      }
    } catch (e) {
      if (kDebugMode) print('❌ Refresh failed: $e');
    }

    return false;
  }

  /// Check if extension is currently available
  bool get isExtensionAvailable => _isExtensionAvailable;

  /// Get last update timestamp
  DateTime? get lastUpdate => _lastUpdate;

  /// Get detailed status information
  Map<String, dynamic> getStatus() {
    return {
      'extension_available': _isExtensionAvailable,
      'client_id': _clientId,
      'computer_name': _computerName,
      'last_update': _lastUpdate?.toIso8601String(),
      'has_system_info': _systemInfo != null,
      'system_info_keys': _systemInfo?.keys.toList(),
    };
  }

  /// Enhanced fallback client ID with more entropy
  Future<String> _getFallbackClientId() async {
    final navigator = html.window.navigator;
    final screen = html.window.screen;
    final performance = html.window.performance;

    final components = [
      navigator.userAgent ?? '',
      navigator.platform ?? '',
      navigator.language ?? '',
      '${navigator.hardwareConcurrency ?? 0}',
      '${screen?.width ?? 0}x${screen?.height ?? 0}',
      '${screen?.colorDepth ?? 0}',
      DateTime.now().timeZoneOffset.inMinutes.toString(),
      performance.timing.domContentLoadedEventEnd.toString() ?? '',
      html.window.location.hostname,
    ];

    final combined = components.where((c) => c!.isNotEmpty).join('|');
    final bytes = utf8.encode(combined);
    final digest = sha256.convert(bytes);

    final timestamp = DateTime.now().millisecondsSinceEpoch.toString().substring(8);
    return 'FALLBACK-${digest.toString().substring(0, 8).toUpperCase()}-$timestamp';
  }

  /// Enhanced fallback computer name
  String _getFallbackComputerName() {
    final navigator = html.window.navigator;
    final platform = navigator.platform?.replaceAll(' ', '').toUpperCase() ?? 'WEB';
    final cores = navigator.hardwareConcurrency ?? 0;
    final lang = navigator.language?.toUpperCase().replaceAll('-', '') ?? 'XX';
    final timestamp = DateTime.now().millisecondsSinceEpoch.toString().substring(8);

    return 'WEB-$platform-${cores}C-$lang-$timestamp';
  }

  /// Enhanced fallback system info
  Map<String, dynamic> _getFallbackSystemInfo() {
    final navigator = html.window.navigator;
    final screen = html.window.screen;
    final performance = html.window.performance;

    return {
      'browser': {
        'userAgent': navigator.userAgent,
        'platform': navigator.platform,
        'language': navigator.language,
        'languages': navigator.languages,
        'hardwareConcurrency': navigator.hardwareConcurrency,
        'cookieEnabled': navigator.cookieEnabled,
        'onLine': navigator.onLine,
        'vendor': navigator.vendor,
        'maxTouchPoints': navigator.maxTouchPoints,
      },
      'screen': {
        'width': screen?.width,
        'height': screen?.height,
        'availWidth': screen?.available.width,
        'availHeight': screen?.available.height,
        'colorDepth': screen?.colorDepth,
        'pixelDepth': screen?.pixelDepth,
      },
      'performance': {
        'timing': performance.timing,
        'memory': performance.memory,
      },
      'location': {
        'hostname': html.window.location.hostname,
        'protocol': html.window.location.protocol,
        'timezone': DateTime.now().timeZoneOffset.inHours,
      },
      'fallback': true,
      'generated_at': DateTime.now().toIso8601String(),
    };
  }

  /// Create a tracked document with comprehensive metadata
  Future<Map<String, dynamic>> createTrackedDocument({
    required String documentType,
    required Map<String, dynamic> documentData,
    String? userId,
    Map<String, dynamic>? additionalMetadata,
  }) async {
    final clientId = await getClientId();
    final computerName = await getComputerName();
    final systemInfo = await getSystemInfo();
    final timestamp = DateTime.now();

    final documentId = '${documentType}_${timestamp.millisecondsSinceEpoch}_${clientId.split('-').last}';

    return {
      'document': {
        'id': documentId,
        'type': documentType,
        'data': documentData,
        'created_at': timestamp.toIso8601String(),
        'version': '1.0',
      },
      'tracking': {
        'client_id': clientId,
        'computer_name': computerName,
        'user_id': userId ?? 'anonymous',
        'session_id': _generateSessionId(),
        'extension_available': _isExtensionAvailable,
        'system_info': systemInfo,
        'browser_info': {
          'url': html.window.location.href,
          'referrer': html.document.referrer,
          'title': html.document.title,
          'timestamp': timestamp.toIso8601String(),
        },
        'metadata': additionalMetadata ?? {},
      }
    };
  }

  /// Generate a unique session ID
  String _generateSessionId() {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final random = (timestamp * 31) % 100000;
    return 'SESSION-${timestamp.toString().toUpperCase()}-$random';
  }

  /// Dispose of resources
  void dispose() {
    _availabilityController.close();
  }
}

/// Enhanced demo widget with better UI and error handling
class ERPExtensionDemo extends StatefulWidget {
  @override
  _ERPExtensionDemoState createState() => _ERPExtensionDemoState();
}

class _ERPExtensionDemoState extends State<ERPExtensionDemo> {
  final _service = ERPExtensionService.instance;

  bool _loading = true;
  String _clientId = '';
  String _computerName = '';
  bool _extensionAvailable = false;
  Map<String, dynamic>? _systemInfo;
  String _lastError = '';
  DateTime? _lastUpdate;
  StreamSubscription<bool>? _availabilitySubscription;

  @override
  void initState() {
    super.initState();
    _initializeService();
    _setupAvailabilityListener();
  }

  @override
  void dispose() {
    _availabilitySubscription?.cancel();
    super.dispose();
  }

  void _setupAvailabilityListener() {
    _availabilitySubscription = _service.onAvailabilityChanged.listen((available) {
      if (mounted) {
        setState(() {
          _extensionAvailable = available;
        });

        if (available) {
          _loadClientInfo();
        }
      }
    });
  }

  Future<void> _initializeService() async {
    setState(() {
      _loading = true;
      _lastError = '';
    });

    try {
      final success = await _service.initialize();
      await _loadClientInfo();

      setState(() {
        _loading = false;
        _extensionAvailable = success;
      });

    } catch (e) {
      setState(() {
        _loading = false;
        _extensionAvailable = false;
        _lastError = e.toString();
        _clientId = 'Error loading';
        _computerName = 'Error loading';
      });
    }
  }

  Future<void> _loadClientInfo() async {
    try {
      final clientId = await _service.getClientId();
      final computerName = await _service.getComputerName();
      final systemInfo = await _service.getSystemInfo();

      if (mounted) {
        setState(() {
          _clientId = clientId;
          _computerName = computerName;
          _systemInfo = systemInfo;
          _lastUpdate = _service.lastUpdate;
          _lastError = '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _lastError = e.toString();
        });
      }
    }
  }

  Future<void> _refreshClientInfo() async {
    setState(() => _loading = true);

    try {
      await _service.refresh();
      await _loadClientInfo();
    } catch (e) {
      setState(() => _lastError = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _createTestDocument() async {
    try {
      final document = await _service.createTrackedDocument(
        documentType: 'test_document',
        documentData: {
          'title': 'Test Document ${DateTime.now().millisecondsSinceEpoch}',
          'content': 'This is a test document created at ${DateTime.now()}',
          'priority': 'high',
          'tags': ['test', 'demo', 'erp'],
        },
        userId: 'demo_user',
        additionalMetadata: {
          'app_version': '1.0.0',
          'feature_flags': ['new_ui', 'enhanced_tracking'],
        },
      );

      if (kDebugMode) {
        print('✅ Created document: ${document['document']['id']}');
        print('🔍 Tracked by: ${document['tracking']['client_id']}');
        print('📊 Full tracking data: ${jsonEncode(document['tracking'])}');
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('✅ Document Created Successfully'),
                SizedBox(height: 4),
                Text(
                  'ID: ${document['document']['id']}',
                  style: TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ],
            ),
            duration: Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (kDebugMode) print('❌ Document creation failed: $e');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('❌ Failed to create document: $e'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 3),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Enhanced ERP Extension Demo'),
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
        elevation: 2,
        actions: [
          if (!_loading)
            IconButton(
              icon: Icon(Icons.refresh),
              onPressed: _refreshClientInfo,
              tooltip: 'Refresh Client Info',
            ),
        ],
      ),
      body: _loading
          ? Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Initializing ERP Extension...'),
          ],
        ),
      )
          : SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Status Card
            Card(
              elevation: 4,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.extension, color: Colors.indigo),
                        SizedBox(width: 8),
                        Text(
                          'Extension Status',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          _extensionAvailable ? Icons.check_circle : Icons.warning,
                          color: _extensionAvailable ? Colors.green : Colors.orange,
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Text(
                          _extensionAvailable ? 'Extension Available' : 'Using Fallback Mode',
                          style: TextStyle(
                            color: _extensionAvailable ? Colors.green : Colors.orange,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    if (_lastUpdate != null) ...[
                      SizedBox(height: 8),
                      Text(
                        'Last Updated: ${_lastUpdate!.toLocal().toString().split('.')[0]}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey[600],
                        ),
                      ),
                    ],
                    if (_lastError.isNotEmpty) ...[
                      SizedBox(height: 8),
                      Container(
                        padding: EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.red[50],
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: Colors.red[200]!),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.error_outline, color: Colors.red, size: 16),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _lastError,
                                style: TextStyle(color: Colors.red[700], fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            SizedBox(height: 16),

            // Client Information Card
            Card(
              elevation: 4,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.computer, color: Colors.blue),
                        SizedBox(width: 8),
                        Text(
                          'Client Information',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    SizedBox(height: 12),
                    _buildInfoRow('Client ID:', _clientId),
                    _buildInfoRow('Computer Name:', _computerName),
                    if (_systemInfo != null && !_systemInfo!['fallback']) ...[
                      _buildInfoRow('CPU Cores:', '${_systemInfo!['cpu']?['numOfProcessors'] ?? 'N/A'}'),
                      _buildInfoRow('Memory:', '${(_systemInfo!['memory']?['capacity'] ?? 0) / (1024 * 1024 * 1024)} GB'),
                      if (_systemInfo!['displays'] != null && _systemInfo!['displays'].isNotEmpty)
                        _buildInfoRow('Display:', '${_systemInfo!['displays'][0]['workArea']['width']}x${_systemInfo!['displays'][0]['workArea']['height']}'),
                    ],
                  ],
                ),
              ),
            ),

            SizedBox(height: 16),

            // System Information Card
            if (_systemInfo != null)
              Card(
                elevation: 4,
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.info, color: Colors.teal),
                          SizedBox(width: 8),
                          Text(
                            'System Information',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      SizedBox(height: 12),
                      _buildInfoRow('Browser:', '${_systemInfo!['browser']?['platform'] ?? 'Unknown'}'),
                      _buildInfoRow('Language:', '${_systemInfo!['browser']?['language'] ?? 'Unknown'}'),
                      _buildInfoRow('Online:', '${_systemInfo!['browser']?['onLine'] ?? false}'),
                      _buildInfoRow('Data Source:', _systemInfo!['fallback'] == true ? 'Fallback' : 'Extension'),
                    ],
                  ),
                ),
              ),

            SizedBox(height: 24),

            // Actions
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _createTestDocument,
                    icon: Icon(Icons.add_circle_outline),
                    label: Text('Create Test Document'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                      padding: EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: _initializeService,
                  icon: Icon(Icons.refresh),
                  label: Text('Retry'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                    padding: EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: TextStyle(fontWeight: FontWeight.w500, color: Colors.grey[700]),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontFamily: 'monospace',
                color: Colors.grey[800],
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}