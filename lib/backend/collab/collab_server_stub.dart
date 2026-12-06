import '../../core/collab/collab_hub.dart';
import '../web_client_bundle.dart';
import 'collab_server_contract.dart';

export 'collab_server_contract.dart';

const bool collabSupported = false;

CollabTransport createCollabTransport(
  CollabHub hub, {
  WebClientBundle? webClient,
}) => throw UnsupportedError('Shared editing is not available here.');
