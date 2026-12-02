#!/usr/bin/env ruby
# _test/news_latest_test.rb — which entries the front door's Latest band shows (_plugins/news.rb `latest`),
# against a small synthetic log:
#
#     ruby _test/news_latest_test.rb
#
#   newest    the newest entry of each kind, in the order tutorial, story, release
#   absent    a kind with no entry is left out, and an empty log gives an empty band
#   others    an app, dataset, data, site or paper entry is never a card, however new
#   build     image, card and video of a hand-written row reach its entry
require "minitest/autorun"

unless defined?(Jekyll)
  module Jekyll
    class Page; end
    class Generator
      def self.safe(*) = nil
      def self.priority(*) = nil
    end
  end
end
require_relative "../_plugins/news"

class NewsLatestTest < Minitest::Test
  FakeSite = Struct.new(:data, :config)

  def e(type, date, title) = { "type" => type, "date" => date, "title" => title }

  def test_newest_of_each_kind_in_order
    log = [e("release", "2026-11-26", "r2"), e("tutorial", "2026-11-30", "t2"), e("story", "2026-11-16", "s1"),
           e("tutorial", "2026-11-12", "t1"), e("release", "2026-11-25", "r1")]
    assert_equal %w[t2 s1 r2], CalCOFI::News.latest(log).map { |x| x["title"] }
  end

  def test_absent_kind_is_left_out
    assert_equal ["r1"], CalCOFI::News.latest([e("release", "2026-11-25", "r1")]).map { |x| x["title"] }
    assert_equal [], CalCOFI::News.latest([])
  end

  def test_other_kinds_are_never_cards
    log = %w[app dataset data site paper].map { |t| e(t, "2027-01-01", t) } + [e("story", "2026-01-01", "s1")]
    assert_equal ["s1"], CalCOFI::News.latest(log).map { |x| x["title"] }
  end

  def test_card_fields_reach_the_entry
    row  = { "date" => "2026-11-30", "type" => "tutorial", "title" => "t", "body" => "long", "url" => "/t/",
             "image" => "/images/latest/t.jpg", "card" => "short", "video" => true }
    site = FakeSite.new({ "news" => [row, row.merge("title" => "plain").reject { |k, _| %w[image card video].include?(k) }] }, {})
    got  = CalCOFI::News.build(site)
    t    = got.find { |x| x["title"] == "t" }
    assert_equal ["/images/latest/t.jpg", "short", true], t.values_at("image", "card", "video")
    refute got.find { |x| x["title"] == "plain" }.key?("image")
  end
end
