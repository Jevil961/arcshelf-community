import 'package:arcshelf/screens/reader_screen.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('top outward gesture requests the previous chapter', () {
    expect(
      readerScrollBoundaryAction(
        extentBefore: 0,
        extentAfter: 500,
        lastDirection: ScrollDirection.forward,
        isBoundaryEvent: true,
      ),
      ReaderScrollBoundaryAction.previous,
    );
  });

  test('bottom outward gesture requests the next chapter', () {
    expect(
      readerScrollBoundaryAction(
        extentBefore: 500,
        extentAfter: 0,
        lastDirection: ScrollDirection.reverse,
        isBoundaryEvent: true,
      ),
      ReaderScrollBoundaryAction.next,
    );
  });

  test('short content uses gesture direction to choose its boundary', () {
    expect(
      readerScrollBoundaryAction(
        extentBefore: 0,
        extentAfter: 0,
        lastDirection: ScrollDirection.forward,
        isBoundaryEvent: true,
      ),
      ReaderScrollBoundaryAction.previous,
    );
    expect(
      readerScrollBoundaryAction(
        extentBefore: 0,
        extentAfter: 0,
        lastDirection: ScrollDirection.reverse,
        isBoundaryEvent: true,
      ),
      ReaderScrollBoundaryAction.next,
    );
  });

  test('overscroll sign works even before a direction notification', () {
    expect(
      readerScrollBoundaryAction(
        extentBefore: 0,
        extentAfter: 500,
        lastDirection: ScrollDirection.idle,
        isBoundaryEvent: true,
        overscroll: -12,
      ),
      ReaderScrollBoundaryAction.previous,
    );
    expect(
      readerScrollBoundaryAction(
        extentBefore: 500,
        extentAfter: 0,
        lastDirection: ScrollDirection.idle,
        isBoundaryEvent: true,
        overscroll: 12,
      ),
      ReaderScrollBoundaryAction.next,
    );
  });

  test('ordinary scroll updates do not trigger chapter navigation', () {
    expect(
      readerScrollBoundaryAction(
        extentBefore: 0,
        extentAfter: 0,
        lastDirection: ScrollDirection.reverse,
        isBoundaryEvent: false,
      ),
      ReaderScrollBoundaryAction.none,
    );
  });
}
