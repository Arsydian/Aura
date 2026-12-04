// Series browse ordering: books sort by their series sequence, not title.
import 'package:aura/api/models/library_item.dart';
import 'package:aura/features/library/library_browse_screen.dart';
import 'package:flutter_test/flutter_test.dart';

LibraryItem book(String title, String? sequence) => LibraryItem.fromJson({
      'id': title,
      'mediaType': 'book',
      'media': {
        'metadata': {
          'title': title,
          if (sequence != null)
            'series': {'id': 'ser1', 'name': 'Saga', 'sequence': sequence},
        },
      },
    });

void main() {
  test('orders by numeric sequence, not alphabetically', () {
    final items = [book('Alpha', '10'), book('Zulu', '2'), book('Mike', '1')];
    sortBySeriesSequence(items);
    expect(items.map((i) => i.metadata.title), ['Mike', 'Zulu', 'Alpha']);
  });

  test('fractional sequences ("2.5" novellas) sort between whole numbers', () {
    final items = [book('Three', '3'), book('TwoAndAHalf', '2.5'), book('Two', '2')];
    sortBySeriesSequence(items);
    expect(items.map((i) => i.metadata.title), ['Two', 'TwoAndAHalf', 'Three']);
  });

  test('books without a sequence come last, alphabetically', () {
    final items = [book('NoSeqB', null), book('First', '1'), book('NoSeqA', null)];
    sortBySeriesSequence(items);
    expect(items.map((i) => i.metadata.title), ['First', 'NoSeqA', 'NoSeqB']);
  });
}
