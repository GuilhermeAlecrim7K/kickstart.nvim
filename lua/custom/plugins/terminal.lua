local last_opened = nil

local claude_terminal = nil

local function toggle_claude_terminal()
  if claude_terminal ~= nil then
    claude_terminal:toggle()
    return
  end

  -- No running session: ask whether to start a new one or resume a previous one
  local choice = vim.fn.confirm('Claude Code session', '&New\n&Resume', 1)
  if choice == 0 then
    return
  end

  local Terminal = require('toggleterm.terminal').Terminal
  claude_terminal = Terminal:new {
    cmd = choice == 2 and 'claude --resume' or 'claude',
    direction = 'float',
    display_name = 'Claude Code',
    close_on_exit = true,
    on_exit = function()
      claude_terminal = nil
    end,
  }
  claude_terminal:toggle()
end

local function new_shell(command, display_name)
  local toggleterm_terminal = require 'toggleterm.terminal'
  local Terminal = toggleterm_terminal.Terminal
  return Terminal:new {
    cmd = command,
    display_name = display_name,
    close_on_exit = true,
  }
end

-- Right hand keys mapped to terminal ids 1..8, the same index shown by TermSelect
local slot_keys = { 'j', 'k', 'l', ';', 'u', 'i', 'o', 'p' }

local function switch_to_terminal(id)
  local toggleterm_terminal = require 'toggleterm.terminal'
  local term = toggleterm_terminal.get(id, true)
  if term == nil then
    vim.notify('No terminal on slot ' .. slot_keys[id], vim.log.levels.INFO)
    return
  end

  if term:is_focused() and term:is_float() then
    term:close()
    return
  end

  for _, other in ipairs(toggleterm_terminal.get_all(true)) do
    if other.id ~= id and other:is_open() then
      other:close()
    end
  end

  if term:is_open() then
    term:close()
  end
  term:open(nil, 'float')
  last_opened = term
end

local function refresh_slot_keymaps()
  local toggleterm_terminal = require 'toggleterm.terminal'
  for id, key in ipairs(slot_keys) do
    local term = toggleterm_terminal.get(id, true)
    -- Empty slots stay mapped, so the key never falls through to a motion, but hidden from which-key
    local desc = term and (id .. ': ' .. term:_display_name()) or 'which_key_ignore'
    vim.keymap.set('n', '<leader>\\' .. key, function()
      switch_to_terminal(id)
    end, { desc = desc })
  end
end

local function apply_terminal_name(term, name)
  term.display_name = name
  -- The float title is only built on open, so update it in place for an open float
  if term:is_float() and term.window and vim.api.nvim_win_is_valid(term.window) then
    vim.api.nvim_win_set_config(term.window, { title = name })
  end
  refresh_slot_keymaps()
end

local function prompt_terminal_name(term)
  vim.ui.input({ prompt = 'Rename terminal ' .. term.id .. ': ', default = term:_display_name() }, function(name)
    if name == nil then
      return
    end
    name = vim.trim(name)
    if name == '' then
      vim.notify('Empty name. Terminal not renamed.', vim.log.levels.WARN)
      return
    end
    apply_terminal_name(term, name)
  end)
end

-- Renames the focused terminal; outside a terminal, picks one from the open terminals
local function rename_terminal()
  local toggleterm_terminal = require 'toggleterm.terminal'
  local focused_id = toggleterm_terminal.get_focused_id()
  local focused = focused_id and toggleterm_terminal.get(focused_id, true)
  if focused then
    prompt_terminal_name(focused)
    return
  end

  local terms = toggleterm_terminal.get_all(true)
  if #terms == 0 then
    vim.notify('No terminals to rename', vim.log.levels.INFO)
    return
  end
  if #terms == 1 then
    prompt_terminal_name(terms[1])
    return
  end

  vim.ui.select(terms, {
    prompt = 'Rename terminal',
    format_item = function(term)
      return term.id .. ': ' .. term:_display_name()
    end,
  }, function(term)
    if term then
      prompt_terminal_name(term)
    end
  end)
end

local main_shell = nil

local function get_main_shell()
  if main_shell == nil then
    local Terminal = require('toggleterm.terminal').Terminal
    main_shell = Terminal:new {
      display_name = 'PowerShell',
      close_on_exit = true,
    }
  end
  return main_shell
end

return {
  'akinsho/toggleterm.nvim',
  version = '*',
  event = 'VeryLazy',
  config = function()
    require('toggleterm').setup {
      size = function(term)
        if term.direction == 'horizontal' then
          return vim.o.lines * 0.35
        elseif term.direction == 'vertical' then
          return vim.o.columns * 0.35
        else
          return 20
        end
      end,
      autochdir = true,
      start_in_insert = false,
      direction = 'float',
    }

    local toggleterm_terminal = require 'toggleterm.terminal'

    -- Preload main shell terminal
    get_main_shell():spawn()
    refresh_slot_keymaps()

    -- Scheduled: toggleterm drops the terminal from its list in its own TermClose handler
    vim.api.nvim_create_autocmd({ 'TermOpen', 'TermClose' }, {
      callback = function()
        vim.schedule(refresh_slot_keymaps)
      end,
    })

    vim.api.nvim_create_autocmd('FileType', {
      pattern = 'toggleterm',
      callback = function(args)
        local id = toggleterm_terminal.get_focused_id()
        if id == nil then
          return
        end

        local term = toggleterm_terminal.get(id, true)
        if term == nil then
          return
        end

        last_opened = term

        local function force_direction(new_direction)
          if not term:is_open() then
            term:open(nil, new_direction)
          elseif term.direction ~= new_direction then
            term:close()
            term:open(nil, new_direction)
          end
        end

        -- keymaps to switch terminal visualization
        vim.keymap.set('n', '<leader>\\f', function()
          force_direction 'float'
        end, { buffer = args.buf, desc = 'Switch to [F]loating Visualization' })
        vim.keymap.set('n', '<leader>\\v', function()
          force_direction 'vertical'
        end, { buffer = args.buf, desc = 'Switch to [V]ertical Visualization' })
        vim.keymap.set('n', '<leader>\\h', function()
          force_direction 'horizontal'
        end, { buffer = args.buf, desc = 'Switch to [H]orizontal Visualization' })
      end,
    })

    -- TODO: Personalize picker shortcuts (delete, open as float/vert/horiz)
    vim.keymap.set('n', '<leader>\\s', '<cmd>TermSelect<cr>', { desc = '[S]elect Terminal Session' })
    vim.keymap.set('n', '<leader>\\r', rename_terminal, { desc = '[R]ename Terminal' })
    vim.keymap.set('n', '<leader>\\t', function()
      if last_opened ~= nil then
        last_opened:toggle()
      else
        get_main_shell():toggle()
      end
    end, { desc = '[T]oggle Most Recent Terminal or Main' })

    vim.keymap.set('n', '<leader>\\m', function()
      get_main_shell():toggle()
    end, { desc = 'Toggle [M]ain Shell Terminal' })

    if vim.fn.executable 'claude' == 1 then
      vim.keymap.set('n', '<leader>\\c', toggle_claude_terminal, { desc = 'Toggle [C]laude Code' })
    end

    vim.keymap.set('n', '<leader>\\n', function()
      local shell_cmd = vim.fn.input('Enter shell command: ', '', 'file')
      if shell_cmd == '' then
        print 'No command entered. Aborting terminal creation.'
        return
      end
      -- Extract just the command name (without arguments)
      local cmd_name = shell_cmd:match '^(%S+)'
      if vim.fn.executable(cmd_name) == 0 then
        print('Error: "' .. cmd_name .. '" is not executable or not found in PATH.')
        return
      end
      local display_name = vim.fn.input('Enter terminal display name: ', shell_cmd, 'file')
      local new_terminal = new_shell(shell_cmd, display_name)
      new_terminal:open()
    end, { desc = 'Spawn [N]ew Custom Terminal' })
  end,
}
