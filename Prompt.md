# Project Scope
I need you to make me a Roblox UI library that supports strictly VR.


## API 
### Menu creation
```luau
local Lib = loadstring(game:HttpGet("UrlOfLib"))()
local Menu = Lib.new({
  Title = "Questie", -- Title
  AccentColor = Color3.new(0, 1, 0), -- or pass a callback that returns a Color3
  Scale = 0.5, -- Scale of the menu
  Hand = "Left", -- Hand that holds the menu, the other hand will be the pointer. Can also be "Right"
})

local Categories = {
  Main = Menu:AddCategory("Main"),
}

Categories.Main:AddButton({
  Label = "Button",
  Callback = function()
    print("Button Pressed")
  end
})
Categories.Main:AddToggle({
    Label = "Toggle",
    Callback = function(v: boolean)
        print("Toggle is now " .. tostring(v))
    end
})
Categories.Main:AddSlider({
    Label = "Slider",
    Min = 0,
    Max = 360,
    Value = 0,
    Callback = function(v: number)
        print("New value is " .. tostring(v))
    end
})
Categories.Main:AddInput({
    Label = "Input",
    Value = "ExampleText",
    Callback = function(v: string)
        print("Input value got updated to \"" .. v .. "\"")
    end
})
Categories.Main:AddColorpicker({
    Label = "Color Picker",
    Value = Color3.new(1, 1, 1),
    Callback = function(v: Color3)
        print("Color Picker changed to " .. tostring(v))
    end
})
```
### VR Inputs
`Menu:GetInputs()` should return a snapshot of the current inputs, such as triggers, grips, A/B/X/Y, tracking positions, and tracking rotations.
```luau
local Lib = loadstring(game:HttpGet("UrlOfLib"))()
local Menu = Lib.new({
  Title = "Questie", -- Title
  AccentColor = Color3.new(0, 1, 0), -- or pass a callback that returns a Color3
  Scale = 0.5, -- Scale of the menu
  Hand = "Left", -- Hand that holds the menu, the other hand will be the pointer. Can also be "Right"
})

local snapshot = Menu:GetInputs()
```
### World helpers
The library should be able to help with positioning of parts and 3d ui (such as world-space tracers, text, and healthbars)
```luau
Menu:Line(origin: Vector3, target: Vector3, color: Color3)
Menu:Box(position: Vector3, size: Vector3, color: Color3, alwaysOnTop: boolean?)
Menu:Text(position: Vector3, textSize: number, color: Color3, font: Enum.Font?, alwaysOnTop: boolean?)
Menu:Boxhandle(position: Vector3, size: Vector3, color: Color3, alwaysOnTop: boolean?)
```