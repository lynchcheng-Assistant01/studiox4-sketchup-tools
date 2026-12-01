# Run on a disposable copy of the X4 complex scene. Exercises the actual
# tool callbacks and geometry; key/mouse dispatch and menu choice are scripted.
require 'json'
require_relative 'scene'
module X4WindowsToolEvents
  class MenuChoices
    attr_reader :commands
    def initialize; @commands = {}; end
    def add_item(label, &command); @commands[label] = command; end
  end

  class Trial
    CASES = %i[key_only key_then_return return_then_key repeated_key menu_direction menu_cancel escape].freeze
    def initialize(model, expected_path, &finished)
      @m, @path, @finished = model, File.expand_path(expected_path), finished
      @ft = StudioX4::FaceTiles
      @checks, @saved, @index = [], [], 0
    end
    def guarded?
      Sketchup.active_model == @m && File.expand_path(@m.path) == @path
    end
    def start
      raise 'Dedicated complex scene required' unless guarded? && !@m.active_path && @m.get_attribute(X4ComplexScene::DICT, 'scene') == X4ComplexScene::ID
      @host = Sketchup.platform
      override(Sketchup, :platform) { :platform_win }
      old_select = @m.method(:select_tool)
      override(@m, :select_tool) do |tool|
        @tool = tool if tool.is_a?(@ft::DatumTool)
        old_select.call(tool)
      end
      original_report = @ft.method(:report_result)
      override(@ft, :report_result) do |r, model|
        @replies << r
        original_report.call(r, model)
      end
      override(UI, :messagebox) { |msg, *_| @messages << msg.to_s; IDOK }
      override(UI, :inputbox) { |_, defaults, *_| defaults.dup }
      @m.start_operation('X4 Windows tool input fixture', true)
      @parent = @m.entities.add_group
      @parent.name = 'Windows 驗收專用放樣面'
      @corner = Geom::Point3d.new(100000.mm, -100000.mm, 0)
      @face = @parent.entities.add_face([[0,0],[2400,0],[2400,1800],[0,1800]].map { |x,y| @corner.offset(X_AXIS,x.mm).offset(Y_AXIS,y.mm) })
      @m.commit_operation
      @m.active_path = [@parent]
      @view = @m.active_view
      target = @face.bounds.center
      @view.camera = Sketchup::Camera.new(target.offset(Z_AXIS,6000.mm),target,Y_AXIS,false)
      @view.zoom(@face)
      @source_ids = @parent.entities.to_a.map(&:persistent_id).sort
      later(0.1) { start_case }
    rescue StandardError => e
      finish(e)
    end
    def override(obj, name, &implementation)
      own = obj.singleton_methods(false).include?(name)
      original = obj.method(name)
      @saved << [obj, name, own, original]
      # Bind the test callback to this trial rather than to the API module.
      obj.define_singleton_method(name) { |*args| implementation.call(*args) }
    end
    def later(delay, &block)
      UI.start_timer(delay,false) do
        begin
          raise 'Active scratch model changed' unless guarded?
          block.call
        rescue StandardError => e
          finish(e)
        end
      end
    end
    def start_case
      return finish if @index == CASES.length
      @name = CASES[@index]
      @replies, @messages, @tool = [], [], nil
      @m.selection.clear
      @m.selection.add(@face)
      @ft.prompt
      raise 'Normal menu handler did not activate datum tool' unless @tool
      raise 'Enter accepted before datum' if @tool.onKeyDown(13,1,0,@view)
      pixel=@view.screen_coords(@corner)
      @tool.onMouseMove(0,pixel.x.round,pixel.y.round,@view)
      @tool.onLButtonDown(0,pixel.x.round,pixel.y.round,@view)
      raise 'Unexpected key consumed' if @tool.onKeyDown(65,1,0,@view)
      enter=-> { raise 'Windows VK_RETURN was not handled' unless @tool.onKeyDown(13,1,0,@view) }
      case @name
      when :key_only then enter.call
      when :key_then_return then enter.call; @tool.onReturn(@view)
      when :return_then_key then @tool.onReturn(@view); enter.call
      when :repeated_key then enter.call; enter.call; enter.call
      when :menu_direction, :menu_cancel
        menu=MenuChoices.new
        @tool.getMenu(menu,0,pixel.x.round,pixel.y.round,@view)
        label= @name == :menu_cancel ? '取消面磁磚分割' : '採用地板最長邊'
        menu.commands.fetch(label).call
      when :escape then @tool.onCancel(0,@view)
      end
      @deadline=Process.clock_gettime(Process::CLOCK_MONOTONIC)+15
      later(0.15) { observe }
    end
    def observe
      if @replies.empty?
        raise 'Completion callback timed out' if Process.clock_gettime(Process::CLOCK_MONOTONIC) > @deadline
        return later(0.08) { observe }
      end
      cancelled = [:escape,:menu_cancel].include?(@name)
      r=@replies.first
      products=@parent.entities.grep(Sketchup::Group)
      area=r[:layout_m2]
      ok = if cancelled
             r[:cancelled] == true && products.empty? && @messages.empty?
           else
             r[:ok] && products.length==1 && r[:tiles]==12 && r[:clipped]==0 &&
               area && (area-4.276908).abs < 1e-6 && @messages.length==1
           end
      @current = {test:@name, ok:!!ok && @replies.length==1, results:@replies.length, groups:products.length,
                  tiles:r[:tiles], clipped:r[:clipped], area_m2:area, cancelled:!!r[:cancelled]}
      Sketchup.undo unless cancelled || products.empty?
      later(0.1) do
        @current[:source_restored] = @parent.valid? && @parent.entities.to_a.map(&:persistent_id).sort == @source_ids
        @current[:ok] &&= @current[:source_restored]
        @checks << @current
        raise "Geometry or undo mismatch in #{@name}" unless @current[:ok]
        @index+=1
        start_case
      end
    end
    def finish(error=nil)
      return if @done
      @done=true
      if guarded? && @parent && @parent.valid?
        @m.select_tool(nil)
        @m.active_path=nil
        @parent.erase!
      end
      @saved.reverse_each do |obj,name,own,original|
        own ? obj.define_singleton_method(name,original) : obj.singleton_class.send(:remove_method,name)
      end
      @finished.call({ok: error.nil? && @checks.length == CASES.length, native_platform:@host, simulated_platform: :platform_win,
                      ruby_platform:RUBY_PLATFORM, sketchup:Sketchup.version, checks:@checks,error:error&.message})
    end
  end
end
