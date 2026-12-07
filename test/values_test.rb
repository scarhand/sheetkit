# frozen_string_literal: true

require_relative "test_helper"

# Escapes, WallTime and references (SPECIFICATION.md, 6.4).
class ValuesTest < Minitest::Test
  def test_escapes
    assert_equal "a\rb", SheetKit::Escapes.decode("a_x000D_b")
    assert_equal "_x0041_", SheetKit::Escapes.decode("_x005F_x0041_")
    assert_equal "\u{1F600}", SheetKit::Escapes.decode("_xD83D__xDE00_")
    assert_equal "_xD800_ x", SheetKit::Escapes.decode("_xD800_ x")
    assert_equal "_x12_ _xZZZZ_", SheetKit::Escapes.decode("_x12_ _xZZZZ_")
  end

  def test_wall_time
    date = Date.new(2026, 11, 16)
    time = SheetKit::WallTime.new(date, 27_000)

    assert_equal "2026-11-16T07:30:00", time.to_s
    assert_equal "2026-11-16T07:30:00.250", SheetKit::WallTime.new(date, Rational(108_001, 4)).to_s
    assert_equal time, SheetKit::WallTime.new(date, Rational(27_000))
    assert_equal time.hash, SheetKit::WallTime.new(date, 27_000).hash
    assert_operator time, :<, SheetKit::WallTime.new(date, 27_001)
    assert_operator time, :<, SheetKit::WallTime.new(date + 1, 0)
    assert_predicate time, :frozen?
    assert_raises(ArgumentError) { SheetKit::WallTime.new(date, 86_400) }
    assert_raises(ArgumentError) { SheetKit::WallTime.new(date, -1) }
    assert_raises(ArgumentError) { SheetKit::WallTime.new("2026-11-16", 0) }
  end

  def test_references
    assert_equal [7, 2], SheetKit::Reference.parse("C7")
    assert_equal [7, 2], SheetKit::Reference.parse("$c$7")
    assert_equal [1_048_576, 16_383], SheetKit::Reference.parse("XFD1048576")
    %w[A0 A01 1A A ABCD1 A12345678 A1B C-7].each { |text| assert_nil SheetKit::Reference.parse(text), text }
    assert_equal [[2, 0], [6, 2]], SheetKit::Reference.parse_range("C6:A2")
    assert_equal [[1, 1], [1, 1]], SheetKit::Reference.parse_range("B1")
    assert_nil SheetKit::Reference.parse_range("A1:B2:C3")
  end
end
