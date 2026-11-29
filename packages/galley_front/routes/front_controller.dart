import 'package:galley_front/galley_front.dart';
import 'package:galley_front/revali.dart';
import 'package:revali_router/revali_router.dart';

/// Every request, handed to the [FrontDoor], which alone decides what answers it: no route
/// here is the door's routing, so none can disagree with it. One handler per method revali
/// routes (it answers `OPTIONS` itself, from the app's `cors`). `*path` matches the root as
/// well (served on revali_router 5.3.0): a handler of the root's own was shown by a mutation
/// to change nothing.
@Controller('')
final class FrontController {
  /// The controller of [door].
  const FrontController(this.door);

  /// The door every request is handed to.
  final FrontDoor door;

  Future<void> _hand(Request request, Response response) =>
      RevaliExchange.hand(request, response, door.answer);

  @Get('*path')
  Future<void> get({required Request request, required Response response}) =>
      _hand(request, response);

  @Head('*path')
  Future<void> head({required Request request, required Response response}) =>
      _hand(request, response);

  @Post('*path')
  Future<void> post({required Request request, required Response response}) =>
      _hand(request, response);

  @Put('*path')
  Future<void> put({required Request request, required Response response}) =>
      _hand(request, response);

  @Patch('*path')
  Future<void> patch({required Request request, required Response response}) =>
      _hand(request, response);

  @Delete('*path')
  Future<void> delete({required Request request, required Response response}) =>
      _hand(request, response);
}
