# frozen_string_literal: true

require 'minitest/autorun'
require 'minitest/mock'
require_relative '../extensions/tubes/studiox4_tubes/update_service'

module UI
  def self.start_timer(*) end
  def self.stop_timer(*) end
end

module Sketchup
  def self.platform
    :platform_osx
  end

  def self.version
    '27.0.300'
  end

  def self.extensions
    []
  end

  def self.find_support_file(*) end
end

class ModelingUpdateServiceTest < Minitest::Test
  Service = StudioX4::ExtensionConsole::Service
  OWNER = 'lynchcheng-Assistant01'
  CATALOG_URL = "https://raw.githubusercontent.com/#{OWNER}/studiox4-sketchup-tools/main/catalog/console-v2.json"
  LEGACY_CATALOG_URL = "https://raw.githubusercontent.com/#{OWNER}/studiox4-sketchup-tools/main/catalog/releases.json"
  TILES_REPO = "#{OWNER}/studiox4-face-tiles"
  FAMILY_REPO = "#{OWNER}/studiox4-sketchup-tools"
  FAMILY_TAG = 'v2026.12.3.2'
  RENDERER_REPO = "#{OWNER}/studiox4-render-downloads"
  LEGACY_IDS = %w[face_tiles fillet louvres tubes].freeze
  CATALOG_ASSETS = {
    'renderer' => 'StudioX4-OpenAI-Render-3.11-mac-windows.rbz',
    'face_tiles' => 'studiox4-face-tiles-v1.12.2.rbz',
    'fillet' => 'studiox4-fillet-v2.5.2.rbz',
    'louvres' => 'studiox4-louvres-v2.4.2.rbz',
    'tubes' => 'studiox4-tubes-v1.4.2.rbz',
    'shell' => 'x4-shell-v1.0.2.rbz',
    'slicer' => 'x4-slicer-v1.0.2.rbz',
    'bezier_line' => 'x4-bezier-line-v1.0.2.rbz',
    'material_replacer' => 'x4-material-replacer-v1.0.2.rbz',
    'solid_inspector' => 'x4-solid-inspector-v1.0.2.rbz'
  }.freeze
  CATALOG_VERSIONS = %w[3.11 1.12.2 2.5.2 2.4.2 1.4.2 1.0.2 1.0.2 1.0.2 1.0.2 1.0.2].freeze
  PRODUCT_DEFINITIONS = File.read(File.expand_path('../catalog/product-definitions.json', __dir__)).freeze
  BYTES = 'verified binary update'.b.freeze

  class Fixture < Service
    attr_reader :requests, :installs
    attr_accessor :installer

    def initialize(**callbacks)
      super(**callbacks)
      @requests = []
      @installs = []
      @installer = ->(_path) { true }
    end

    def reply(request, value = nil, error = nil)
      request[:callback].call(value, error)
    end

    private

    def fetch(url, limit, kind, &callback)
      @requests << { url: url, limit: limit, kind: kind, callback: callback }
    end

    def install_archive(path)
      @installs << [path, File.binread(path)]
      @installer.call(path)
    end
  end

  def setup
    @inventory = { 'face_tiles' => loaded('1.9.99'), 'fillet' => loaded('2.3.1'),
                   'louvres' => loaded('2.2.0'), 'tubes' => loaded('1.2.2') }
    @busy = false
    @warehouse = false
    @published = []
    @on_publish = nil
    @inventory_error = false
    @service = make_service
  end

  def loaded(version)
    { presence: 'loaded', version: version }
  end

  def make_service
    inventory = -> { raise 'inventory unavailable' if @inventory_error; @inventory }
    Fixture.new(inventory: inventory, busy: -> { @busy }, warehouse: -> { @warehouse },
                publish: -> { @published << @service.state; @on_publish.call if @on_publish })
  end

  def no_install_requests(id)
    before = @service.requests.length
    refute @service.install(id, 'install')
    refute @service.install(id, 'update')
    assert_equal before, @service.requests.length
  end

  def asset(id, version, repo, tag, bytes = BYTES, **changes)
    filename = "studiox4-#{id.tr('_', '-')}-v#{version}.rbz"
    release_asset(filename, repo, tag, bytes, **changes)
  end

  def release_asset(filename, repo, tag, bytes = BYTES, **changes)
    {
      'name' => filename,
      'browser_download_url' => "https://github.com/#{repo}/releases/download/#{tag}/#{filename}",
      'state' => 'uploaded', 'size' => bytes.bytesize, 'digest' => "sha256:#{Digest::SHA256.hexdigest(bytes)}"
    }.merge(changes.transform_keys(&:to_s))
  end

  def tiles_release(tag = 'v1.10.2', **changes)
    release(tag, [asset('face_tiles', tag.delete_prefix('v'), TILES_REPO, tag)], **changes)
  end

  def family_release(**changes)
    release(FAMILY_TAG, [asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG),
                         asset('louvres', '2.2.0', FAMILY_REPO, FAMILY_TAG),
                         asset('tubes', '1.2.1', FAMILY_REPO, FAMILY_TAG)], **changes)
  end

  def renderer_release(tag = 'v3.10', **changes)
    filename = "StudioX4-OpenAI-Render-#{tag.delete_prefix('v')}-mac-windows.rbz"
    release(tag, [release_asset(filename, RENDERER_REPO, tag)], **changes)
  end

  def full_family_release
    filenames = CATALOG_ASSETS.reject { |id, _| %w[renderer face_tiles].include?(id) }.values
    family_release(assets: filenames.map { |filename| release_asset(filename, FAMILY_REPO, FAMILY_TAG) })
  end

  def release(tag, assets, **changes)
    {
      'tag_name' => tag, 'draft' => false, 'prerelease' => false,
      'body' => '  更新說明 <文字>  ', 'assets' => assets
    }.merge(changes.transform_keys(&:to_s))
  end

  def catalog_request
    @service.requests.reverse.find { |request| request[:kind] == :catalog }
  end

  def legacy_catalog(tiles = tiles_release, family = family_release, renderer: renderer_release)
    { 'schema' => 1, 'releases' => { TILES_REPO => tiles, FAMILY_REPO => family, RENDERER_REPO => renderer } }
  end

  def catalog(tiles = tiles_release, family = family_release, renderer: renderer_release)
    legacy_catalog(tiles, family, renderer: renderer).merge('schema' => 2, 'products' => JSON.parse(PRODUCT_DEFINITIONS))
  end

  def reply_catalog(tiles = tiles_release, family = family_release, renderer: renderer_release)
    @service.reply(catalog_request, JSON.generate(catalog(tiles, family, renderer: renderer)))
  end

  def row(id)
    @service.state[:rows].find { |item| item[:id] == id }
  end

  def legacy_states(key)
    LEGACY_IDS.map { |id| row(id).fetch(key) }
  end

  def check_catalog
    @service.check
    reply_catalog
  end

  def test_catalog_reports_individual_numeric_versions
    assert_equal 'idle', row('face_tiles')[:phase]
    @service.check
    @service.check
    assert @service.state[:checking]
    assert_equal 1, @service.requests.length
    assert_equal CATALOG_ASSETS.keys, @service.state[:rows].map { |item| item[:id] }
    assert_equal 'X4格柵/百葉系統', row('louvres')[:name]
    reply_catalog
    refute @service.state[:checking]
    assert_equal %w[available available current current], legacy_states(:phase)
    assert_equal '1.10.2', row('face_tiles')[:version]
    assert_equal '2.3.2', row('fillet')[:version]
    assert_equal '更新說明 <文字>', row('fillet')[:notes]
    @service.install('louvres')
    @service.install('tubes')
    @service.install('unknown')
    assert_equal 1, @service.requests.length
  end

  def test_valid_latest_family_tag_and_missing_asset_are_handled_per_row
    @service.check
    reply_catalog(tiles_release, family_release(assets: family_release['assets'].first(1)))
    assert_equal 'available', row('fillet')[:phase]
    assert_equal 'error', row('louvres')[:phase]
    assert_equal 'error', row('tubes')[:phase]
  end

  def test_invalid_release_flags_and_tags_are_rejected
    [
      tiles_release(draft: true), tiles_release(prerelease: true), tiles_release(draft: nil),
      tiles_release('v1.10.2-alpha.1'), tiles_release('1.10.2'), tiles_release('v01.10.2')
    ].each do |release|
      @service.check
      reply_catalog(release, family_release(tag_name: 'v2026.12.1-beta'))
      assert_equal 'error', row('face_tiles')[:phase]
      assert_equal 'error', row('fillet')[:phase]
      refute @service.state[:checking]
    end
  end

  def test_asset_exact_name_upload_url_digest_and_size
    bad_assets = [
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, name: 'StudioX4-Fillet-v2.3.2.rbz'),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, browser_download_url: 'https://example.test/file.rbz'),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, browser_download_url:
            "https://github.com:8443/#{FAMILY_REPO}/releases/download/#{FAMILY_TAG}/studiox4-fillet-v2.3.2.rbz"),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, browser_download_url:
            "https://github.com/#{FAMILY_REPO}/releases/download/v2026.12.2/studiox4-fillet-v2.3.2.rbz"),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, state: 'new'),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, digest: nil),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, digest: "sha512:#{'a' * 64}"),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, size: 0),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, size: '1024'),
      asset('fillet', '2.3.2', FAMILY_REPO, FAMILY_TAG, size: 100 * 1024 * 1024)
    ]
    bad_assets.each do |bad|
      @service.check
      reply_catalog(tiles_release, family_release(assets: [bad, family_release['assets'].last]))
      assert_equal 'error', row('fillet')[:phase]
      assert_equal 'current', row('tubes')[:phase]
    end
  end

  def test_duplicate_latest_candidates_and_dedicated_tag_asset_mismatch
    @service.check
    shared = family_release['assets'].first
    family = family_release(assets: [shared, shared.dup])
    tiles = tiles_release(assets: [asset('face_tiles', '1.10.3', TILES_REPO, 'v1.10.2')])
    reply_catalog(tiles, family)
    assert_equal 'error', row('face_tiles')[:phase]
    assert_equal 'error', row('fillet')[:phase]
  end

  def test_catalog_outage_preserves_inventory_and_stale_offers_cannot_be_used
    check_catalog
    assert_equal 'available', row('face_tiles')[:phase]
    assert @service.check
    failed = catalog_request
    @service.reply(failed, nil, 'GitHub 回應 429，請稍後重新檢查。')
    @service.reply(catalog_request, nil, 'GitHub 回應 429，請稍後重新檢查。')
    refute @service.state[:checking]
    assert_equal %w[loaded 2.3.1 error], row('fillet').values_at(:presence, :installed, :phase)
    assert_equal %w[loaded 1.9.99 error], row('face_tiles').values_at(:presence, :installed, :phase)
    assert_match(/429/, row('fillet')[:message])
    no_install_requests('face_tiles')
    assert_equal [CATALOG_URL, CATALOG_URL, LEGACY_CATALOG_URL], @service.requests.map { |request| request[:url] }

    assert @service.check
    @service.reply(failed, JSON.generate(catalog))
    assert_equal 'checking', row('fillet')[:phase]
    reply_catalog
    assert_equal 'available', row('face_tiles')[:phase]
  end

  def test_catalog_rejects_malformed_ambiguous_and_partial_indexes
    partial = catalog
    partial['releases'].delete(RENDERER_REPO)
    wrong_repo = catalog
    wrong_repo['releases']['someone-else/studiox4-render-downloads'] = wrong_repo['releases'].delete(RENDERER_REPO)
    duplicate_schema_key = JSON.generate(catalog).sub('"schema":2', '"schema":1,"schema":2')
    duplicate_digest = JSON.generate(catalog).sub('"digest":"sha256:', '"digest":"invalid","digest":"sha256:')
    wrong_shapes = [partial, wrong_repo, catalog.merge('schema' => 2.0), catalog.merge('schema' => '2'),
                    catalog.merge('schema' => 1), catalog.merge('releases' => []), catalog.merge('extra' => nil)]
    invalid = ['{bad json', 'null', '[]', duplicate_schema_key, duplicate_digest] +
              wrong_shapes.map { |item| JSON.generate(item) }
    invalid.each do |body|
      assert @service.check
      @service.reply(catalog_request, body)
      assert_equal %w[error error error error], legacy_states(:phase)
      refute @service.state[:checking]
      no_install_requests('fillet')
    end
    check_catalog
    assert_equal %w[available available current current], legacy_states(:phase)
  end

  def test_continue_other_tools_after_retaining_restart_status
    check_catalog
    @service.install(:fillet)
    pending = @service.requests.last
    assert_equal :asset, pending[:kind]
    assert_equal BYTES.bytesize, pending[:limit]
    assert @service.state[:installing]
    @service.install(:fillet)
    @service.install(:face_tiles)
    @service.check
    assert_equal 2, @service.requests.length
    2.times { @service.reply(pending, BYTES) }
    assert_equal 1, @service.installs.length
    assert_equal BYTES, @service.installs.first.last
    refute File.exist?(@service.installs.first.first)
    refute File.directory?(File.dirname(@service.installs.first.first))
    assert_equal 'installed', row('fillet')[:phase]
    refute @service.state[:installing]
    @service.check
    reply_catalog
    assert_equal 'installed', row('fillet')[:phase]
    assert_equal 'available', row('face_tiles')[:phase]
    @service.install('face_tiles')
    @service.reply(@service.requests.last, BYTES)
    assert_equal 2, @service.installs.length
    assert_equal %w[installed installed], [row('face_tiles')[:phase], row('fillet')[:phase]]
  end

  def test_download_verifies_length_and_hash_before_creating_file
    [BYTES[1..-1], ('z' * BYTES.bytesize).b].each do |corrupt|
      check_catalog
      @service.install('fillet')
      @service.reply(@service.requests.last, corrupt)
      assert_equal 'error', row('fillet')[:phase]
      assert_match(/SHA-256/, row('fillet')[:message])
      refute @service.state[:installing]
      assert_empty @service.installs
    end
  end

  def test_defers_when_busy_before_download_during_download_and_at_install_notification
    check_catalog
    @busy = true
    @service.install('fillet')
    assert_equal 1, @service.requests.length
    assert_equal 'available', row('fillet')[:phase]

    @busy = false
    @service.install('fillet')
    @busy = true
    @service.reply(@service.requests.last, BYTES)
    assert_equal 'available', row('fillet')[:phase]
    assert_empty @service.installs

    @busy = false
    @on_publish = -> { @busy = true if row('fillet')[:phase] == 'installing' }
    @service.install('fillet')
    @service.reply(@service.requests.last, BYTES)
    assert_equal 'available', row('fillet')[:phase]
    assert_empty @service.installs
    refute @service.state[:installing]
  end

  def test_external_version_change_blocks_downgrade_during_download
    check_catalog
    @service.install('fillet')
    @inventory['fillet'] = loaded('2.10.0')
    @service.reply(@service.requests.last, BYTES)
    assert_equal 'current', row('fillet')[:phase]
    assert_equal '2.10.0', row('fillet')[:installed]
    assert_empty @service.installs
  end

  def test_declined_and_plain_exception_from_installer_clean_up
    [->(_path) { false }, ->(_path) { raise Exception, 'archive failure' },
     ->(_path) { raise Interrupt }].each do |installer|
      check_catalog
      @service.installer = installer
      @service.install('fillet')
      @service.reply(@service.requests.last, BYTES)
      assert_equal 'error', row('fillet')[:phase]
      refute @service.state[:installing]
      refute File.directory?(File.dirname(@service.installs.last.first))
    end
  end

  def test_late_load_and_closed_panel_have_persistent_state
    @inventory.replace('fillet' => loaded('2.3.1'))
    assert_equal CATALOG_ASSETS.keys, @service.state[:rows].map { |item| item[:id] }
    assert_equal 'unknown', row('louvres')[:presence]
    @service.check
    assert_equal 1, @service.requests.length
    @inventory['louvres'] = loaded('2.1.0')
    assert_equal 'checking', row('louvres')[:phase]
    @inventory['face_tiles'] = loaded('1.10.0')
    assert_equal 'checking', row('face_tiles')[:phase]
    @on_publish = -> { raise 'dialog is closed' }
    reply_catalog
    assert_equal 'available', row('fillet')[:phase]
    assert_equal 'available', row('louvres')[:phase]
    assert_equal 'available', row('face_tiles')[:phase]
  end

  def test_only_valid_running_version_can_be_updated
    @inventory.replace('fillet' => loaded('2.3.1-beta'), 'other' => loaded('1.0.0'))
    check_catalog
    assert_equal [CATALOG_URL], @service.requests.map { |request| request[:url] }
    assert_equal %w[unknown loaded unknown unknown], legacy_states(:presence)
    assert_equal 'error', row('fillet')[:phase]
  end

  def test_state_snapshots_and_same_revision_reload
    check_catalog
    snap = @service.state
    snap[:rows].first[:phase].replace('fake')
    snap[:rows].first[:id].replace('fake')
    assert_equal 'available', row('face_tiles')[:phase]
    previous = Service.instance_method(:check)
    load File.expand_path('../extensions/tubes/studiox4_tubes/update_service.rb', __dir__)
    assert_equal previous, Service.instance_method(:check)
  end
  def test_reentrant_notification_during_busy_does_not_republish
    check_catalog
    @busy = true
    count = 0
    @on_publish = lambda do
      count += 1
      @service.install('fillet') if count == 1
    end
    @service.install('fillet')
    assert_equal 1, count
    assert_equal 'available', row('fillet')[:phase]
    assert_empty @service.installs
  end

  def test_download_with_malformed_live_version_fails_closed
    check_catalog
    @service.install('fillet')
    impostor = Object.new
    def impostor.to_s
      '2.3.1'
    end
    @inventory['fillet'] = loaded(impostor)
    @service.reply(@service.requests.last, BYTES)
    assert_empty @service.installs
    assert_equal 'error', row('fillet')[:phase]
  end

  def test_non_utf8_metadata_does_not_leave_rows_stuck
    @service.check
    @service.reply(catalog_request, JSON.generate(catalog).b.sub('1.10.2', "\xFF".b))
    assert_equal 'error', row('face_tiles')[:phase]
    assert_equal 'error', row('fillet')[:phase]
    refute @service.state[:checking]
  end

  def test_unpaired_surrogate_in_release_fields_finishes_check_and_allows_retry
    @inventory.replace(CATALOG_ASSETS.transform_values { { presence: 'missing' } })
    metadata = catalog(tiles_release, full_family_release)
    family = metadata.fetch('releases').fetch(FAMILY_REPO)
    fillet = family.fetch('assets').find { |asset| asset['name'] == CATALOG_ASSETS.fetch('fillet') }
    cases = {
      'tag_name' => [family, CATALOG_ASSETS.keys - %w[renderer face_tiles]],
      'name' => [fillet, ['fillet']],
      'digest' => [fillet, ['fillet']]
    }
    cases.each do |field, (record, affected)|
      original = record.fetch(field)
      record[field] = 'surrogate_placeholder'
      body = JSON.generate(metadata).sub('surrogate_placeholder') { '\uDC00' }
      record[field] = original
      begin
        JSON.parse(body)
      rescue JSON::ParserError
        # Strict JSON parsers may reject the whole document during decoding.
        affected = CATALOG_ASSETS.keys
      end

      assert @service.check
      @service.reply(catalog_request, body)
      refute @published.last[:checking], field
      @published.last[:rows].each do |row|
        expected = affected.include?(row[:id]) ? 'error' : 'installable'
        assert_equal expected, row[:phase], "#{field} for #{row[:id]}"
      end
      no_install_requests('fillet')
    end

    assert @service.check
    @service.reply(catalog_request, JSON.generate(metadata))
    assert @published.last[:rows].all? { |row| row[:phase] == 'installable' }
  end


  def test_catalog_distinguishes_one_loaded_and_three_missing_extensions
    @inventory.replace('face_tiles' => loaded('1.10.2'), 'fillet' => { presence: 'missing' },
                       'louvres' => { presence: 'missing' }, 'tubes' => { presence: 'missing' })
    assert_equal %w[loaded missing missing missing], legacy_states(:presence)
    assert_equal 'idle', row('tubes')[:phase]
    assert_nil row('louvres')[:installed]
    no_install_requests('tubes')
    check_catalog
    assert_equal %w[current installable installable installable], legacy_states(:phase)
    assert_equal [:catalog], @service.requests.map { |request| request[:kind] }
    assert_empty @service.installs
  end

  def test_catalog_two_loaded_two_missing_uses_distinct_intents
    @inventory['louvres'] = { presence: 'missing' }
    @inventory['tubes'] = { presence: 'missing' }
    check_catalog
    assert_equal %w[available available installable installable], legacy_states(:phase)
    refute @service.install('fillet', 'install')
    refute @service.install('tubes', 'update')
    refute @service.install('tubes')
    refute @service.install('tubes', :install)
    assert_equal 1, @service.requests.length
    assert @service.install('tubes', 'install')
    refute @service.install('fillet', 'update')
    request = @service.requests.last
    assert_match(%r{/studiox4-tubes-v1\.2\.1\.rbz\z}, request[:url])
    @service.reply(request, BYTES)
    assert_equal ['studiox4-tubes-v1.2.1.rbz'], @service.installs.map { |entry| File.basename(entry.first) }
    assert_equal %w[available available installable installed], legacy_states(:phase)
  end

  def test_disabled_unloaded_and_unknown_never_gain_actions
    @inventory.replace('face_tiles' => { presence: 'missing' },
                       'fillet' => { presence: 'disabled', version: '2.3.1' },
                       'louvres' => { presence: 'unloaded', version: '2.1.0' })
    @service.check
    assert_equal 1, @service.requests.length
    reply_catalog
    assert_equal %w[installable idle idle idle], legacy_states(:phase)
    assert_equal %w[missing disabled unloaded unknown], legacy_states(:presence)
    assert_equal '2.3.1', row('fillet')[:installed]
    assert_match(/停用/, row('fillet')[:message])
    assert_match(/未載入/, row('louvres')[:message])
    assert_match(/無法確認/, row('tubes')[:message])
    %w[fillet louvres tubes].each { |id| no_install_requests(id) }
    assert_empty @service.installs
  end

  def test_unreadable_and_inconsistent_inventory_is_unknown_and_clears_offers
    check_catalog
    @inventory_error = true
    assert_equal ['unknown'] * 10, @service.state[:rows].map { |item| item[:presence] }
    no_install_requests('fillet')
    assert @service.check
    reply_catalog
    @inventory_error = false
    @inventory['fillet'] = { presence: 'missing', version: '2.3.1' }
    @inventory['tubes'] = 'missing'
    assert_equal 'unknown', row('fillet')[:presence]
    assert_equal 'unknown', row('tubes')[:presence]
    no_install_requests('fillet')
    assert_empty @service.installs
  end

  def test_hash_default_does_not_count_as_explicit_absence
    @inventory = Hash.new { |_, _| { presence: 'missing' } }
    @inventory['face_tiles'] = loaded('1.10.2')
    @inventory['louvres'] = Hash.new { |_, key| key == 'presence' ? 'missing' : nil }
    assert_equal %w[loaded unknown unknown unknown], legacy_states(:presence)
    @service.check
    assert_equal 1, @service.requests.length
    no_install_requests('fillet')
    no_install_requests('louvres')
  end

  def test_presence_strings_from_inventory_cannot_mutate_existing_offer
    presence = String.new('missing')
    @inventory['fillet'] = { presence: presence }
    check_catalog
    assert_equal 'installable', row('fillet')[:phase]
    presence.replace('unloaded')
    assert_equal %w[unloaded idle], row('fillet').values_at(:presence, :phase)
    no_install_requests('fillet')
  end

  def test_stale_install_button_cannot_turn_into_update
    @inventory['fillet'] = { presence: 'missing' }
    check_catalog
    assert_equal 'installable', row('fillet')[:phase]
    @inventory['fillet'] = loaded('2.3.1')
    refute @service.install('fillet', 'install')
    refute @service.install('fillet', 'update')
    assert_equal 1, @service.requests.length
    check_catalog
    assert_equal 'available', row('fillet')[:phase]
    refute @service.install('fillet', 'install')
    assert @service.install('fillet', 'update')
  end

  def test_fresh_install_is_invalidated_if_inventory_changes_during_download
    %w[loaded disabled unloaded unknown].each do |presence|
      @inventory['fillet'] = { presence: 'missing' }
      check_catalog
      assert @service.install('fillet', 'install')
      @inventory['fillet'] = { presence: presence, version: '2.3.1' }
      @service.reply(@service.requests.last, BYTES)
      assert_equal presence, row('fillet')[:presence]
      refute_includes %w[installed installable available], row('fillet')[:phase]
      assert_empty @service.installs
    end
  end

  def test_observed_inventory_change_is_sticky_during_download
    @inventory['fillet'] = { presence: 'missing' }
    check_catalog
    @service.install('fillet', 'install')
    @inventory['fillet'] = { presence: 'unloaded', version: '2.3.1' }
    assert_equal 'unloaded', row('fillet')[:presence]
    @inventory['fillet'] = { presence: 'missing' }
    assert_equal 'missing', row('fillet')[:presence]
    @service.reply(@service.requests.last, BYTES)
    assert_empty @service.installs
    assert_equal 'error', row('fillet')[:phase]
  end

  def test_loaded_base_version_change_also_invalidates_verified_offer
    check_catalog
    assert @service.install('fillet', 'update')
    @inventory['fillet'] = loaded('2.3.0')
    @service.reply(@service.requests.last, BYTES)
    assert_empty @service.installs
    assert_equal 'error', row('fillet')[:phase]
  end

  def test_local_state_changes_during_installing_notification_are_safe
    @inventory['fillet'] = { presence: 'missing' }
    check_catalog
    @on_publish = lambda do
      @inventory['fillet'] = { presence: 'disabled', version: '2.3.1' } if row('fillet')[:phase] == 'installing'
    end
    @service.install('fillet', 'install')
    @service.reply(@service.requests.last, BYTES)
    assert_empty @service.installs
    assert_equal 'disabled', row('fillet')[:presence]
    assert_match(/停用/, row('fillet')[:message])
  end

  def test_immediate_registration_preserves_pending_restart_and_other_offers
    @inventory['fillet'] = { presence: 'missing' }
    @inventory['louvres'] = { presence: 'missing' }
    check_catalog
    @service.installer = lambda do |_path|
      @inventory['fillet'] = loaded('2.3.2')
      assert_equal 'installing', row('fillet')[:phase]
      true
    end
    @service.install('fillet', 'install')
    request = @service.requests.last
    2.times { @service.reply(request, BYTES) }
    assert_equal 1, @service.installs.length
    assert_equal %w[loaded 2.3.2 installed], row('fillet').values_at(:presence, :installed, :phase)
    assert_equal 'installable', row('louvres')[:phase]
    check_catalog
    assert_equal 'installed', row('fillet')[:phase]
    no_install_requests('fillet')
    @inventory['fillet'] = { presence: 'unloaded', version: '2.3.2' }
    assert_equal 'installed', row('fillet')[:phase]
    @service = make_service
    assert_equal %w[unloaded 2.3.2 idle], row('fillet').values_at(:presence, :installed, :phase)
  end

  def test_fresh_install_failure_allows_explicit_retry
    @inventory['fillet'] = { presence: 'missing' }
    check_catalog
    assert @service.install('fillet', 'install')
    @service.reply(@service.requests.last, nil, '連線逾時')
    assert_equal 'error', row('fillet')[:phase]
    assert_empty @service.installs

    check_catalog
    @service.installer = ->(_file) { false }
    @service.install('fillet', 'install')
    @service.reply(@service.requests.last, BYTES)
    assert_equal 'error', row('fillet')[:phase]
    refute File.directory?(File.dirname(@service.installs.last.first))

    check_catalog
    @service.installer = ->(_file) { true }
    @service.install('fillet', 'install')
    @service.reply(@service.requests.last, BYTES)
    assert_equal 'missing', row('fillet')[:presence]
    assert_equal 'installed', row('fillet')[:phase]
    no_install_requests('fillet')
  end


  def test_one_catalog_request_offers_all_ten_and_installs_only_the_selected_product
    @inventory.replace(CATALOG_ASSETS.transform_values { { presence: 'missing' } })
    assert @service.check
    assert_equal [CATALOG_URL], @service.requests.map { |request| request[:url] }
    refute @service.check
    reply_catalog(tiles_release('v1.12.2'), full_family_release, renderer: renderer_release('v3.11'))
    refute @service.state[:checking]
    assert_equal CATALOG_ASSETS.keys, @service.state[:rows].map { |item| item[:id] }
    assert_equal CATALOG_VERSIONS, @service.state[:rows].map { |item| item[:version] }
    assert @service.state[:rows].all? { |item| item[:phase] == 'installable' }
    assert_empty @service.installs

    CATALOG_ASSETS.each do |id, filename|
      before = @service.requests.length
      assert @service.install(id, 'install'), id
      assert_equal before + 1, @service.requests.length
      request = @service.requests.last
      assert_equal :asset, request[:kind]
      assert_equal filename, File.basename(request[:url])
      @service.reply(request, BYTES)
      assert_equal filename, File.basename(@service.installs.last.first)
      assert_equal 'installed', row(id)[:phase]
    end
    assert_equal CATALOG_ASSETS.values, @service.installs.map { |entry| File.basename(entry.first) }
  end

  def test_renderer_release_uses_numeric_components_and_treats_an_omitted_patch_as_zero
    [
      ['3.8', 'v3.9', 'available'],
      ['3.9', 'v3.10', 'available'],
      ['3.10.0', 'v3.10', 'current'],
      ['3.10.1', 'v3.10', 'current'],
      ['3.10', 'v3.10.1', 'available']
    ].each do |installed, tag, phase|
      @inventory.replace('renderer' => loaded(installed))
      assert @service.check, installed
      reply_catalog(renderer: renderer_release(tag))
      assert_equal [installed, tag.delete_prefix('v'), phase], row('renderer').values_at(:installed, :version, :phase)
    end
    assert @service.requests.all? { |request| request[:url] == CATALOG_URL }
  end

  def test_renderer_requires_a_strict_tag_and_its_matching_mac_windows_archive
    @inventory.replace('renderer' => loaded('3.9'))
    mismatches = [
      renderer_release('v03.10'),
      renderer_release('v3.10-beta.1'),
      renderer_release('3.10'),
      renderer_release(assets: [release_asset('StudioX4-OpenAI-Render-3.9-mac-windows.rbz', RENDERER_REPO, 'v3.10')]),
      renderer_release(assets: [release_asset('StudioX4-OpenAI-Render-3.10-mac.rbz', RENDERER_REPO, 'v3.10')]),
      renderer_release(assets: [release_asset('StudioX4-OpenAI-Render-3.10-mac-windows.rbz',
                                              RENDERER_REPO, 'v3.10', digest: nil)]),
      renderer_release(assets: [release_asset('StudioX4-OpenAI-Render-3.10-mac-windows.rbz',
                                              FAMILY_REPO, 'v3.10')])
    ]
    mismatches.each do |release|
      assert @service.check
      reply_catalog(renderer: release)
      assert_equal 'error', row('renderer')[:phase]
      no_install_requests('renderer')
    end
  end

  def test_invalid_renderer_metadata_leaves_family_and_tiles_installable
    @inventory.replace(CATALOG_ASSETS.transform_values { { presence: 'missing' } })
    @service.check
    reply_catalog(tiles_release, full_family_release, renderer: nil)
    refute @service.state[:checking]
    assert_equal 'error', row('renderer')[:phase]
    no_install_requests('renderer')
    (CATALOG_ASSETS.keys - ['renderer']).each { |id| assert_equal 'installable', row(id)[:phase] }
    assert @service.install('slicer', 'install')
    assert_match(%r{/x4-slicer-v1[.]0[.]2[.]rbz$}, @service.requests.last[:url])
  end

  def test_family_out_of_range_date_does_not_interrupt_other_channels
    @inventory['renderer'] = { presence: 'missing' }
    @service.check
    invalid_family = family_release(tag_name: "v2026.#{'9' * 25}.1")
    reply_catalog(tiles_release, invalid_family)

    refute @service.state[:checking]
    assert_equal 'error', row('fillet')[:phase]
    assert_match(/版本標籤無效/, row('fillet')[:message])
    assert_equal 'available', row('face_tiles')[:phase]
    assert_equal 'installable', row('renderer')[:phase]
  end

  def test_renderer_lock_begins_at_native_install_and_persists_until_restart
    @inventory.replace('renderer' => loaded('3.9'), 'shell' => { presence: 'missing' })
    @service.check
    reply_catalog(tiles_release, full_family_release)
    refute @service.install_locked?('renderer')
    assert @service.install('renderer')
    refute @service.install_locked?('renderer')

    during_install = nil
    @service.installer = lambda do |_path|
      during_install = [@service.install_locked?('renderer'), @service.install_locked?('shell')]
      true
    end
    @service.reply(@service.requests.last, BYTES)
    assert_equal [true, false], during_install
    assert @service.install_locked?('renderer')
    assert_equal 'installable', row('shell')[:phase]
    refute make_service.install_locked?('renderer')
  end

  def test_batch_installs_only_selected_eligible_products_in_catalog_order
    @inventory.replace(CATALOG_ASSETS.transform_values { { presence: 'missing' } })
    @inventory['face_tiles'] = loaded('1.10.2')
    @inventory['slicer'] = { presence: 'disabled', version: '1.0.2' }
    assert @service.check
    reply_catalog(tiles_release, full_family_release)

    assert_respond_to @service, :install_batch
    refute @service.install_batch([])
    assert_equal({ phase: 'idle', pending: [], installed: [], failed: [] }, @service.state[:batch])
    selection = ['shell', 'face_tiles', :fillet, 'fillet', 'slicer', 'unknown']
    assert @service.install_batch(selection)
    selection.clear
    snapshot = @service.state[:batch]
    snapshot[:pending].first.replace('unselected')
    snapshot[:pending].clear
    snapshot[:phase].replace('finished')
    assert_equal({ phase: 'running', pending: %w[fillet shell], installed: [], failed: [] }, @service.state[:batch])
    refute @service.install_batch(['louvres'])
    assert_equal 'studiox4-fillet-v2.5.2.rbz', File.basename(@service.requests.last[:url])
    @service.reply(@service.requests.last, BYTES)
    assert_equal 'x4-shell-v1.0.2.rbz', File.basename(@service.requests.last[:url])
    @service.reply(@service.requests.last, BYTES)
    assert_equal({ phase: 'finished', pending: [], installed: %w[fillet shell], failed: [] }, @service.state[:batch])
    assert_equal %w[studiox4-fillet-v2.5.2.rbz x4-shell-v1.0.2.rbz], @service.installs.map { |item| File.basename(item.first) }
    assert_equal %w[installed installed], %w[fillet shell].map { |id| row(id)[:phase] }
  end

  def test_batch_retry_downloads_only_failed_products_and_keeps_restart_locks
    @inventory.replace('fillet' => { presence: 'missing' }, 'shell' => { presence: 'missing' })
    assert @service.check
    reply_catalog(tiles_release, full_family_release)

    assert_respond_to @service, :install_batch
    assert @service.install_batch(%w[fillet shell])
    fillet_download = @service.requests.last
    @service.reply(fillet_download, 'corrupt')
    assert_match(/SHA-256/, row('fillet')[:message])
    @service.reply(@service.requests.last, BYTES)
    assert @service.install_locked?('shell')
    assert_equal({ phase: 'finished', pending: [], installed: ['shell'], failed: ['fillet'] }, @service.state[:batch])

    assert @service.retry_batch
    assert_equal fillet_download[:url], @service.requests.last[:url]
    @service.reply(fillet_download, BYTES)
    assert_equal 1, @service.installs.length
    @service.reply(@service.requests.last, BYTES)
    assert_equal({ phase: 'finished', pending: [], installed: %w[shell fillet], failed: [] }, @service.state[:batch])
    assert_equal %w[x4-shell-v1.0.2.rbz studiox4-fillet-v2.5.2.rbz], @service.installs.map { |item| File.basename(item.first) }
  end

  def test_single_install_after_failed_batch_keeps_restart_lock_on_batch_retry
    @inventory.replace('fillet' => { presence: 'missing' }, 'louvres' => { presence: 'missing' })
    check_catalog
    assert @service.install_batch(%w[fillet louvres])
    @service.reply(@service.requests.last, nil, '連線逾時')
    @service.reply(@service.requests.last, nil, '連線逾時')

    check_catalog
    assert @service.install('fillet', 'install')
    @service.reply(@service.requests.last, BYTES)
    assert @service.install_locked?('fillet')
    assert @service.retry_batch
    assert_match(/studiox4-louvres-v2\.2\.0\.rbz\z/, @service.requests.last[:url])
    @service.reply(@service.requests.last, BYTES)
    assert @service.install_locked?('fillet')
    assert_equal %w[fillet louvres], @service.state[:batch][:installed]
    assert_equal 2, @service.installs.length
  end

  def test_batch_pauses_before_download_and_requires_explicit_resume
    @inventory.replace('fillet' => { presence: 'missing' }, 'louvres' => { presence: 'missing' })
    check_catalog
    initial_requests = @service.requests.length
    @busy = true

    assert_respond_to @service, :install_batch
    assert @service.install_batch(%w[fillet louvres])
    assert_equal({ phase: 'paused', pending: %w[fillet louvres], installed: [], failed: [] }, @service.state[:batch])
    refute @service.resume_batch
    refute @service.check
    refute @service.install('louvres', 'install')
    @busy = false
    assert_equal initial_requests, @service.requests.length
    assert @service.resume_batch
    assert_equal initial_requests + 1, @service.requests.length
  end

  def test_batch_pauses_before_native_install_then_rechecks_pending_inventory
    @inventory.replace('fillet' => { presence: 'missing' }, 'louvres' => { presence: 'missing' })
    check_catalog
    assert_respond_to @service, :install_batch
    assert @service.install_batch(%w[fillet louvres])
    fillet_download = @service.requests.last
    @on_publish = -> { @busy = true if row('fillet')[:phase] == 'installing' }
    @service.reply(fillet_download, BYTES)
    assert_empty @service.installs
    assert_equal({ phase: 'paused', pending: %w[fillet louvres], installed: [], failed: [] }, @service.state[:batch])

    @on_publish = nil
    @busy = false
    @inventory['fillet'] = loaded('2.3.0')
    assert @service.resume_batch
    assert_match(/studiox4-louvres-v2\.2\.0\.rbz\z/, @service.requests.last[:url])
    @service.reply(@service.requests.last, BYTES)
    assert_equal({ phase: 'finished', pending: [], installed: ['louvres'], failed: ['fillet'] }, @service.state[:batch])
    assert_match(/狀態已變更/, row('fillet')[:message])
    requests = @service.requests.length
    @service.retry_batch
    assert_equal requests, @service.requests.length
    assert_equal 1, @service.installs.length
  end

  def test_unavailable_versioned_endpoint_falls_back_to_strict_v4_feed
    assert @service.check
    v2_request = @service.requests.last
    assert_equal CATALOG_URL, v2_request[:url]
    @service.reply(v2_request, nil, 'GitHub 回應 404，請稍後重新檢查。')
    assert_equal LEGACY_CATALOG_URL, @service.requests.last[:url]
    assert @service.state[:checking]
    @service.reply(v2_request, '{}')
    assert @service.state[:checking]
    @service.reply(catalog_request, JSON.generate(legacy_catalog))
    refute @service.state[:checking]
    assert_equal CATALOG_ASSETS.keys, @service.state[:rows].map { |item| item[:id] }
    assert @service.install('fillet', 'update')
  end

  def test_legacy_fallback_keeps_trusted_compatibility_and_display_metadata
    @inventory.replace('slicer' => { presence: 'missing' }, 'shell' => { presence: 'missing' })
    feed = catalog(tiles_release, full_family_release)
    slicer = feed['products'].find { |item| item['id'] == 'slicer' }
    slicer.merge!('name' => 'X4 Slicer Windows', 'purpose' => 'Windows 版的肋板工具。', 'platforms' => ['windows'])
    assert @service.check
    @service.reply(catalog_request, JSON.generate(feed))
    assert_equal [false, 'incompatible'], row('slicer').values_at(:compatible, :phase)

    assert @service.check
    @service.reply(catalog_request, nil, 'GitHub 回應 503，請稍後重新檢查。')
    legacy_family = family_release(assets: [release_asset('x4-shell-v1.0.1.rbz', FAMILY_REPO, FAMILY_TAG),
                                            release_asset('x4-slicer-v1.0.1.rbz', FAMILY_REPO, FAMILY_TAG)])
    @service.reply(catalog_request, JSON.generate(legacy_catalog(tiles_release, legacy_family)))

    assert_equal ['X4 Slicer Windows', 'Windows 版的肋板工具。', false, 'incompatible'],
                 row('slicer').values_at(:name, :purpose, :compatible, :phase)
    no_install_requests('slicer')
    refute @service.install_batch(['slicer'])
    assert @service.install_batch(%w[slicer shell])
    assert_equal ['shell'], @service.state[:batch][:pending]
    assert_match(%r{/x4-shell-v1\.0\.1\.rbz\z}, @service.requests.last[:url])
  end

  def test_retry_cannot_bypass_a_new_compatibility_restriction_after_fallback
    @inventory.replace('slicer' => { presence: 'missing' })
    assert @service.check
    reply_catalog(tiles_release, full_family_release)
    assert @service.install_batch(['slicer'])
    @service.reply(@service.requests.last, nil, '連線逾時')

    feed = catalog(tiles_release, full_family_release)
    feed['products'].find { |item| item['id'] == 'slicer' }['min_sketchup'] = 2028
    assert @service.check
    @service.reply(catalog_request, JSON.generate(feed))
    assert @service.check
    @service.reply(catalog_request, nil, 'GitHub 回應 503，請稍後重新檢查。')
    @service.reply(catalog_request, JSON.generate(legacy_catalog(tiles_release, full_family_release)))

    requests = @service.requests.length
    assert @service.retry_batch
    assert_equal requests, @service.requests.length
    assert_equal ['slicer'], @service.state[:batch][:failed]
    assert_match(/不支援/, row('slicer')[:message])
    assert_empty @service.installs
  end

  def test_warehouse_loaded_after_launch_stops_single_and_batch_archive_installs
    @inventory.replace('fillet' => { presence: 'missing' }, 'louvres' => { presence: 'missing' })
    [false, true].each do |batch|
      @warehouse = false
      @service = make_service
      check_catalog
      started = batch ? @service.install_batch(%w[fillet louvres]) : @service.install('fillet', 'install')
      assert started

      @warehouse = true
      @service.reply(@service.requests.last, BYTES)
      assert_empty @service.installs
      assert_match(/Extension Warehouse/, row('fillet')[:message])
      refute @service.install('louvres', 'install')
      refute @service.install_batch(['louvres'])
      refute @service.resume_batch
      assert_equal [:catalog, :asset], @service.requests.map { |request| request[:kind] }
    end
  end

  def test_incompatible_platform_and_version_never_offer_selected_items
    @inventory.replace(CATALOG_ASSETS.transform_values { { presence: 'missing' } })
    feed = catalog(tiles_release, full_family_release)
    feed['products'].find { |item| item['id'] == 'shell' }['min_sketchup'] = 2028
    feed['products'].find { |item| item['id'] == 'slicer' }['platforms'] = ['windows']
    assert @service.check
    @service.reply(catalog_request, JSON.generate(feed))

    %w[shell slicer].each do |id|
      assert_equal [false, 'incompatible'], row(id).values_at(:compatible, :phase)
      no_install_requests(id)
    end
    refute @service.install_batch(%w[shell slicer])
    assert @service.install_batch(%w[slicer louvres shell])
    assert_equal ['louvres'], @service.state[:batch][:pending]
  end

  def added_tool
    { 'id' => 'tags', 'loader' => 'x4_tags', 'name' => 'X4 Tags', 'registered_name' => 'StudioX4 Tag Tools',
      'purpose' => '快速整理標籤。', 'repo' => FAMILY_REPO, 'platforms' => %w[mac windows], 'min_sketchup' => 2027 }
  end

  def catalog_with_added_tool(product = added_tool)
    archive = release_asset('x4-tags-v1.2.3.rbz', FAMILY_REPO, FAMILY_TAG)
    family = full_family_release
    family.fetch('assets') << archive
    catalog(tiles_release, family).tap { |index| index['products'].insert(0, product) }
  end

  def test_confirmed_product_metadata_extends_default_inventory_and_installation
    Dir.mktmpdir do |plugins|
      Sketchup.stub(:find_support_file, plugins) do
        @service = Fixture.new(busy: -> { false }, publish: -> {})
        assert_nil row('tags')
        assert @service.check
        @service.reply(catalog_request, JSON.generate(catalog_with_added_tool))

        assert_equal 'renderer', @service.state[:rows].first[:id]
        assert_equal ['X4 Tags', '快速整理標籤。', true, 'missing', 'installable', '1.2.3'],
                     row('tags').values_at(:name, :purpose, :compatible, :presence, :phase, :version)
        assert @service.install_batch(['tags'])
        assert_equal "https://github.com/#{FAMILY_REPO}/releases/download/#{FAMILY_TAG}/x4-tags-v1.2.3.rbz",
                     @service.requests.last[:url]
        @service.reply(@service.requests.last, BYTES)
        assert @service.install_locked?('tags')

        File.write(File.join(plugins, 'x4_tags.rb'), "extension.version = '1.2.3'\n")
        assert_equal ['unloaded', '1.2.3', 'installed'], row('tags').values_at(:presence, :installed, :phase)
        assert @service.check
        @service.reply(catalog_request, nil, 'GitHub 回應 404，請稍後重新檢查。')
        @service.reply(catalog_request, JSON.generate(legacy_catalog))
        assert @service.install_locked?('tags')
      end
    end
  end

  def test_versioned_metadata_cannot_redirect_tool_identity_or_introduce_another_repo
    invalid_products = [
      added_tool.merge('repo' => 'example/other-tools'),
      added_tool.merge('repo' => TILES_REPO),
      added_tool.merge('loader' => 'x4_shell'),
      added_tool.merge('loader' => 'studiox4_console'),
      added_tool.merge('registered_name' => 'X4 Shell'),
      added_tool.merge('id' => 'fillet'),
      added_tool.merge('platforms' => ['Mac']),
      added_tool.merge('min_sketchup' => '2027')
    ]
    invalid_products.each do |product|
      assert @service.check
      @service.reply(catalog_request, JSON.generate(catalog_with_added_tool(product)))
      refute @service.state[:checking]
      assert_nil row('tags')
      assert_equal 'error', row('fillet')[:phase]
      no_install_requests('fillet')
    end
  end

end

module Sketchup
  module Http
    class Request
      class << self
        attr_accessor :recorded, :start_value
      end

      attr_reader :url, :cancel_count
      attr_accessor :headers

      def initialize(url)
        @url = url
        @cancel_count = 0
        self.class.recorded << self
      end

      def start(&handler)
        @handler = handler
        self.class.start_value
      end

      def respond(code, body = nil, headers = {})
        @handler.call(self, Struct.new(:status_code, :body, :headers).new(code, body, headers))
      end

      def cancel
        @cancel_count += 1
        respond(0)
      end
    end
  end
end

class ModelingGithubHttpTest < Minitest::Test
  NativeRequest = Sketchup::Http::Request
  Publisher = StudioX4::ExtensionConsole::GithubHttp
  CATALOG_URL = ModelingUpdateServiceTest::CATALOG_URL
  LEGACY_CATALOG_URL = ModelingUpdateServiceTest::LEGACY_CATALOG_URL
  ASSET_URL = 'https://github.com/lynchcheng-Assistant01/studiox4-face-tiles/releases/download/v1.10.2/studiox4-face-tiles-v1.10.2.rbz'

  def setup
    NativeRequest.recorded = []
    NativeRequest.start_value = true
    @http = Publisher.new
    @completions = []
    @timers = {}
    @retired = []
  end

  def timers(&block)
    schedule = lambda do |seconds, repeat, &callback|
      assert_equal 60, seconds
      refute repeat
      serial = @timers.length + @retired.length + 1
      @timers[serial] = callback
      serial
    end
    stop = lambda do |id|
      @retired << id
      @timers.delete(id)
    end
    UI.stub(:start_timer, schedule) do
      UI.stub(:stop_timer, stop, &block)
    end
  end

  def test_each_catalog_uses_its_own_pinned_path
    timers do
      fetch(LEGACY_CATALOG_URL, :catalog)
      assert_equal LEGACY_CATALOG_URL, requests.last.url
      requests.last.respond(200, 'legacy feed')
      assert_equal ['legacy feed', nil], @completions.last

      fetch(CATALOG_URL, :catalog)
      requests.last.respond(302, nil, 'Location' => LEGACY_CATALOG_URL)
      assert_equal [LEGACY_CATALOG_URL, CATALOG_URL], requests.map(&:url)
      assert_match(/轉址無效/, @completions.last.last)
      assert_empty @timers
    end
  end

  def fetch(url, kind, limit = 24)
    @http.fetch(url, limit, kind) { |bytes, error| @completions << [bytes, error] }
  end

  def requests
    NativeRequest.recorded
  end

  def test_follows_only_exposed_trusted_redirect_hops_and_consumes_once
    timers do
      fetch(ASSET_URL, :asset)
      original = requests.first
      original.respond(302, '', 'LoCaTiOn' => 'https://release-assets.githubusercontent.com/signed/file?token=short')
      redirect = requests.last
      assert_equal 'https://release-assets.githubusercontent.com/signed/file?token=short', redirect.url
      assert_equal 'application/octet-stream', redirect.headers['Accept']
      original.respond(200, 'duplicate')
      redirect.respond(200, 'verified')
      redirect.respond(200, 'duplicate')
      assert_equal [['verified', nil]], @completions
      assert_empty @timers
    end
  end

  def test_catalog_reads_only_the_pinned_origin_and_path
    timers do
      fetch(CATALOG_URL, :catalog)
      assert_equal [CATALOG_URL], requests.map(&:url)
      assert_equal 'application/json, text/plain', requests.first.headers['Accept']
      requests.first.respond(200, '{}')
      assert_equal ['{}', nil], @completions.last

      [
        CATALOG_URL.sub('https:', 'http:'),
        CATALOG_URL.sub('githubusercontent.com', 'githubusercontent.com:8443'),
        CATALOG_URL.sub('raw.githubusercontent.com', 'user@raw.githubusercontent.com'),
        CATALOG_URL.sub('/main/', '/other/'),
        CATALOG_URL.sub('/lynchcheng-Assistant01/', '/someone-else/'),
        CATALOG_URL + '?modified=true', CATALOG_URL + '#fragment',
        'https://api.github.com/repos/lynchcheng-Assistant01/studiox4-face-tiles/releases/latest',
        'https://objects.githubusercontent.com/release.json', '../different/release.json'
      ].each do |address|
        count = requests.length
        fetch(address, :catalog)
        assert_equal count, requests.length
        assert_match(/轉址無效/, @completions.last.last)
        fetch(CATALOG_URL, :catalog)
        requests.last.respond(302, nil, 'Location' => address)
        assert_equal count + 1, requests.length
        assert_match(/轉址無效/, @completions.last.last)
      end
      assert_empty @timers
    end
  end

  def test_rejects_non_https_nonstandard_port_userinfo_and_impostor_hosts
    rejected = [
      'http://release-assets.githubusercontent.com/path',
      'https://release-assets.githubusercontent.com:9443/path',
      'https://user@github.com/path',
      'https://release-assets.githubusercontent.com.example.test/path',
      'https://example.test/path',
      'ftp://objects.githubusercontent.com/path',
      ''
    ]
    timers do
      rejected.each do |address|
        count = requests.length
        fetch(ASSET_URL, :asset)
        requests.last.respond(307, nil, 'Location' => address)
        assert_equal count + 1, requests.length
        assert_match(/轉址無效/, @completions.last.last)
      end
      assert_equal rejected.length, @completions.length
      assert_empty @timers
    end
  end

  def test_rejects_untrusted_initial_url_without_native_request
    timers do
      fetch('https://example.test/asset', :asset)
      assert_empty requests
      assert_match(/轉址無效/, @completions.last.last)
      assert_empty @timers
    end
  end

  def test_limits_redirect_count_and_detects_loops
    timers do
      fetch(ASSET_URL, :asset)
      5.times do |i|
        requests.last.respond(308, nil, 'Location' => "https://objects.githubusercontent.com/chunk/#{i}")
      end
      assert_equal 5, requests.length
      assert_match(/次數過多/, @completions.last.last)
      fetch(ASSET_URL, :asset)
      requests.last.respond(302, nil, 'Location' => ASSET_URL)
      assert_equal 6, requests.length
      assert_match(/次數過多/, @completions.last.last)
      assert_empty @timers
    end
  end

  def test_timeout_cancels_only_current_hop_and_ignores_callbacks
    timers do
      fetch(ASSET_URL, :asset)
      original = requests.first
      original.respond(302, '', 'Location' => 'https://objects.githubusercontent.com/pending')
      redirect = requests.last
      timer = @timers.values.first
      timer.call
      timer.call
      original.respond(200, 'old')
      redirect.respond(200, 'late')
      assert_match(/逾時/, @completions.last.last)
      assert_equal 1, @completions.length
      assert_equal 1, redirect.cancel_count
      assert_equal 0, original.cancel_count
      assert_empty @timers
      fetch(ASSET_URL, :asset)
      requests.last.respond(200, 'retry worked')
      assert_equal ['retry worked', nil], @completions.last
    end
  end

  def test_rejects_body_limit_http_failure_and_operator_can_retry
    timers do
      fetch(CATALOG_URL, :catalog, 4)
      requests.last.respond(200, 'oversized')
      assert_match(/大小不符/, @completions.last.last)
      fetch(CATALOG_URL, :catalog, 8)
      requests.last.respond(503, 'unavailable')
      assert_match(/503/, @completions.last.last)
      fetch(CATALOG_URL, :catalog, 8)
      requests.last.respond(0)
      assert_match(/無法連線/, @completions.last.last)
      fetch(CATALOG_URL, :catalog, 8)
      requests.last.respond(200, '{}')
      assert_equal ['{}', nil], @completions.last
      assert_empty @timers
    end
  end

  def test_native_request_cannot_start_and_timer_gets_released
    timers do
      NativeRequest.start_value = false
      fetch(CATALOG_URL, :catalog)
      requests.last.respond(200, 'late')
      assert_match(/無法連線/, @completions.last.last)
      assert_equal 1, @completions.length
      assert_empty @timers
    end
  end
end
