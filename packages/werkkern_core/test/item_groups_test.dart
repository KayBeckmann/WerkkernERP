import 'package:test/test.dart';
import 'package:werkkern_core/werkkern_core.dart';

typedef Line = ({String name, String? group});

void main() {
  String? label(Line l) => l.group;
  List<String> names(Iterable<Line> lines) => [for (final l in lines) l.name];

  const a1 = (name: 'a1', group: 'A');
  const b1 = (name: 'b1', group: 'B');
  const a2 = (name: 'a2', group: 'A');
  const loose = (name: 'x', group: null);
  const aNew = (name: 'a-neu', group: 'A');

  test('nachträglich angehängte Position bleibt in ihrer Gruppe, gruppenlose am Ende', () {
    final groups = orderedItemGroups([a1, loose, b1, a2, aNew], label);
    expect([for (final g in groups) g.label], ['A', 'B', null]);
    expect(names(groups[0].items), ['a1', 'a2', 'a-neu']);
    expect(names(groups[1].items), ['b1']);
    expect(names(groups[2].items), ['x']);
  });

  test('Position innerhalb der Gruppe umsortieren', () {
    final moved = moveItemInGroup([a1, b1, a2, aNew], aNew, -2, label);
    expect(names(moved), ['a-neu', 'a1', 'a2', 'b1']);
    expect(names(moveItemInGroup(moved, aNew, -1, label)), names(moved), reason: 'Gruppenrand');
  });

  test('Gruppen umsortieren, gruppenlose bleiben am Ende', () {
    expect(names(moveGroup([a1, loose, b1, a2], 'B', -1, label)), ['b1', 'a1', 'a2', 'x']);
    expect(names(moveGroup([a1, b1], 'A', -1, label)), ['a1', 'b1']);
  });
}
