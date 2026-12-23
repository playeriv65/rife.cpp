import '../model/action.dart';

/// What is kept from one start of the program to the next.
abstract interface class Store {
  Future<Json> read();
  Future<void> write(Json values);
}
