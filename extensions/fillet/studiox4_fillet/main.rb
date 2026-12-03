# ============================================================================
#  StudioX4 圓角倒角 (StudioX4 Fillet & Chamfer)
#  © 2026 StudioX4 乘四建築師事務所 — https://www.studiox4.com
#  作者：程禮譽 Lynch Cheng / StudioX4
# ============================================================================
#
# 選實體上的邊 → 做 3D 圓角（滾球法）或倒角。細節見 solid.rb。
#
Sketchup.require(File.join(File.dirname(__FILE__), 'studiox4_shared'))
Sketchup.require(File.join(File.dirname(__FILE__), 'update_entry'))

module StudioX4
module Fillet

  VERSION    = '2.5.1'
  TOOLNAME   = 'X4圓角倒角系統'
  AUTHOR     = defined?(StudioX4::AUTHOR)     ? StudioX4::AUTHOR     : 'StudioX4 乘四建築師事務所'
  URL        = defined?(StudioX4::URL)        ? StudioX4::URL        : 'https://www.studiox4.com'
  COPYRIGHT  = defined?(StudioX4::COPYRIGHT)  ? StudioX4::COPYRIGHT  : '© 2026 StudioX4'
  STAMP_DICT = defined?(StudioX4::STAMP_DICT) ? StudioX4::STAMP_DICT : 'StudioX4'

  MIN_MM  = 0.1
  MAX_MM  = 100_000.0
  MIN_SEG = 1
  MAX_SEG = 96

  PREFERENCES = 'StudioX4_Fillet'
  KIND_MODES = {
    fillet: '圓角（圓弧）',
    chamfer: '倒角（斜切面）'
  }.freeze

  def self.dbg=(pr); @dbg = pr; end
  def self.dbg(m); @dbg.call(m) if @dbg; end

  def self.mm(v); v.to_f.mm; end
  def self.to_mm(len); len.to_f / 1.mm; end
  def self.vsub(a, b); Geom::Vector3d.new(a.x - b.x, a.y - b.y, a.z - b.z); end

  def self.unit(v)
    return nil unless v
    l = v.length.to_f
    return nil if l < 1e-9
    Geom::Vector3d.new(v.x / l, v.y / l, v.z / l)
  end

  def self.sanitize(opts)
    kind = opts[:kind]
    raise ArgumentError, '請選圓角或倒角' unless KIND_MODES.key?(kind)

    input = opts[:size].to_s.strip
    size = if defined?(Length) && opts[:size].is_a?(Length)
             to_mm(opts[:size])
           elsif input.match?(/\A[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?\z/i)
             Float(input, exception: false)
           elsif !input.empty?
             input += ' mm' if input.match?(/\A[+-]?\d+,\d+\z/)
             parsed = Sketchup.parse_length(input)
             to_mm(parsed) if parsed
           end
    unless size && size.finite? && size.between?(MIN_MM, MAX_MM)
      raise ArgumentError, "尺寸請輸入 #{MIN_MM} 至 #{MAX_MM.to_i} mm，例如 25、2.5 cm 或 1\"。"
    end

    segments = kind == :chamfer ? 1 : Float(opts[:segs].to_s, exception: false)
    unless segments && segments.finite? && segments.between?(MIN_SEG, MAX_SEG) && segments == segments.to_i
      raise ArgumentError, "圓弧分段須為 #{MIN_SEG} 至 #{MAX_SEG} 之間的整數。"
    end
    segments = segments.to_i
    { kind: kind, size: mm(size), segs: segments, size_mm: size, segs_n: segments }
  end

  # ============================ 數位戳印 ============================
  def self.stamp!(ent, o = nil)
    return unless ent && ent.respond_to?(:set_attribute)
    h = if defined?(StudioX4.stamp_base)
          StudioX4.stamp_base(TOOLNAME, VERSION)
        else
          { 'tool' => TOOLNAME, 'version' => VERSION, 'author' => AUTHOR,
            'url' => URL, 'copyright' => COPYRIGHT,
            'stamped_at' => Time.now.strftime('%Y-%m-%d %H:%M:%S %z') }
        end
    h['build'] = fingerprint if fingerprint
    if o
      h['kind']    = o[:kind].to_s
      h['size_mm'] = o[:size_mm].round(3)
      h['segs']    = o[:segs_n]
    end
    h.each { |k, v| ent.set_attribute(STAMP_DICT, k, v) }
  rescue => e
    dbg("戳印失敗：#{e.class}")
  end

  def self.fingerprint
    @fingerprint ||= begin
      if defined?(StudioX4.fingerprint)
        StudioX4.fingerprint(__FILE__)
      else
        require 'digest'
        Digest::SHA256.file(__FILE__).hexdigest[0, 16]
      end
    rescue StandardError, LoadError
      nil
    end
  end

  def self.build_info
    "StudioX4 圓角倒角 v#{VERSION}  build #{fingerprint || '?'}  (#{__FILE__})"
  end

  def self.about_text
    "StudioX4 圓角倒角　v#{VERSION}\n\n" \
    "選實體上的邊，把稜線變成圓弧（圓角）或斜切面（倒角）。\n" \
    "可以只選其中幾條；凸邊、凹邊（內角）都做得出來。\n" \
    "立方體整個選起來、半徑給大一點，就變成抱枕。\n\n" \
    "#{AUTHOR}\n#{URL}\n#{COPYRIGHT}\n\n" \
    "產生的面都會記錄本次使用的參數，方便日後查對。"
  end

  # ============================ 立體（3D）UI ============================
  def self.selected_geometry(model)
    selected = model.selection.to_a.select(&:valid?)
    edges = selected.grep(Sketchup::Edge)
    faces = selected.grep(Sketchup::Face)
    instances = selected.grep(Sketchup::Group) + selected.grep(Sketchup::ComponentInstance)
    unless instances.empty?
      if instances.length != 1 || !edges.empty? || !faces.empty?
        return { ok: false, msg: '一次請選一個實體群組或元件，或同一個實體上的稜線。' }
      end
      source = Solid.instance_source(instances.first, model)
      return source unless source[:ok]

      topology = Solid.shell(source[:faces], source[:edges], model)
      return topology[:ok] ? source : topology
    end

    return { ok: false, no_selection: true } if edges.empty?
    first_face = edges.first.faces.first
    return { ok: false, msg: '選取包含未連到實體的邊。' } unless first_face

    shell_faces = Solid.connected_faces(first_face)
    unless (faces - shell_faces).empty?
      return { ok: false, msg: '所選的面與稜線分屬不同實體。' }
    end
    topology = Solid.shell(shell_faces, edges, model)
    return topology unless topology[:ok]

    context = Solid.raw_context(topology[:parent], model)
    context[:ok] ? topology : context
  end

  def self.prompt_solid
    model = Sketchup.active_model
    editing_path = Array(model.active_path)
    source = selected_geometry(model)
    unless source[:ok]
      if source[:no_selection]
        StudioX4.need_selection(TOOLNAME,
          "• 選一個封閉的實體群組或元件，處理它的所有稜線。\n" \
          "• 只處理部分稜線時，請直接選取同一個實體上的邊。")
      else
        StudioX4.say_error(TOOLNAME, source[:msg])
      end
      return
    end

    last_kind = Sketchup.read_default(PREFERENCES, 'kind', 'fillet')
    label = KIND_MODES.fetch(last_kind.to_s.to_sym, KIND_MODES[:fillet])
    defaults = [label, Sketchup.read_default(PREFERENCES, 'size_mm', '100').to_s,
                Sketchup.read_default(PREFERENCES, 'segments', '8').to_s]
    title = StudioX4.title(TOOLNAME, VERSION, "實體 #{source[:faces].length} 個面／選了 #{source[:edges].length} 條邊")
    loop do
      response = UI.inputbox(
        ['方式', '圓角半徑 R／倒角偏移 D（預設 mm）', '整數分段（僅圓角適用）'],
        defaults, [KIND_MODES.values.join('|'), '', ''], title
      )
      return unless response

      defaults = response
      opts = { kind: KIND_MODES.key(response[0]), size: response[1], segs: response[2] }
      begin
        sanitize(opts)
      rescue ArgumentError => error
        StudioX4.say_error(TOOLNAME, error.message)
        next
      end
      unless model == Sketchup.active_model && Array(model.active_path) == editing_path
        StudioX4.say_error(TOOLNAME, '模型或編輯範圍已切換，請重新選取實體。')
        return
      end
      result = Solid.apply(source[:faces], source[:edges], opts, target: source[:target])
      next if result[:cancelled]
      unless result[:ok]
        StudioX4.say_error(TOOLNAME, result[:msg])
        next if result[:retry_settings]

        return
      end

      settings = result[:settings]
      Sketchup.write_default(PREFERENCES, 'kind', settings[:kind].to_s)
      Sketchup.write_default(PREFERENCES, 'size_mm', settings[:size_mm].to_s)
      Sketchup.write_default(PREFERENCES, 'segments', settings[:segs].to_s) if settings[:kind] == :fillet
      notes = []
      notes << "#{result[:approx]} 個轉角採用近似補面。" if result[:approx].positive?
      notes << "#{result[:skipped]} 條共平面邊未處理。" if result[:skipped].positive?
      total = "已處理 #{result[:edges]} 條稜線、#{result[:corners]} 個轉角，產生 #{result[:faces_made]} 個面。\n" \
              '結果為封閉實體。'
      StudioX4.say(TOOLNAME, StudioX4.done_text(total, notes))
      return
    end
  end

  unless file_loaded?(__FILE__)
    Sketchup.require(File.join(File.dirname(__FILE__), 'solid'))
    m = StudioX4.respond_to?(:menu) ? StudioX4.menu : UI.menu('Extensions').add_submenu('StudioX4')
    command = UI::Command.new('圓角倒角…') { StudioX4.with_catalog_modeling_command('fillet') { prompt_solid } }
    command.tooltip = '圓角倒角'
    command.status_bar_text = '選取實體的邊或整個物件，設定圓角半徑或倒角偏移。'
    command.small_icon = File.join(__dir__, 'icons', 'fillet_24.png')
    command.large_icon = File.join(__dir__, 'icons', 'fillet_32.png')
    m.add_item(command)

    @toolbar = UI::Toolbar.new(TOOLNAME)
    @toolbar.add_item(command)
    @toolbar.get_last_state == TB_NEVER_SHOWN ? @toolbar.show : @toolbar.restore
    # 「關於」由共用層統一放在分頁最後，每支外掛不要各放一個
    StudioX4.register_tool(TOOLNAME, VERSION) if StudioX4.respond_to?(:register_tool)
    file_loaded(__FILE__)
  end

end
end
