-- Douzi drag driver: drag the character around, let go and it springs home
-- with a bounce. While held it hangs from the grab point and swings, kicks
-- its legs, raises its arms and pulls a surprised face; it lands with a happy
-- one. Stretch it far while held and it goes dizzy (x x eyes, wavy mouth);
-- a quick tap sticks its tongue out; left alone it dozes off (droopy eyes,
-- floating zzz). Release fast while thrown at the frame and it slams into the
-- artboard edge, bounces off and pulls a hurt >< face that melts into a
-- teary T T pout before settling back to idle.
--
-- The markup owns the art, the timelines (Idle / Walk / Wave / Cheer / Blink /
-- Ambient / Expression Tour) and the state machine. This script only writes
-- the transform of dedicated wrapper nodes -- never a node a timeline keys --
-- and one view model boolean, `held`, that switches the Drag Pose layer.
--
-- Eyes switch instantly: when the face changes the eye glyphs hard-cut in a
-- single frame (priority tt > hurt > dizzy > happy > normal), no scale-up
-- cross-fade; mouths keep their eased pops and the sleepy droop stays slow.
--
-- Opening show: the machine now enters "Expression Tour" first, a keyed
-- timeline that presents dizzy / tongue / sleepy / hurt >< / teary T T once
-- each. For its first TOUR_TIME seconds this script holds off writing the
-- expression overlays so the timeline owns them; any touch ends the show and
-- hands them right back.
--
-- Nodes it drives, found by name in the artboard:
--   drag_root / swing / squash    the pulled body, its swing about the grab
--                                 point, and the squash-stretch about the feet
--   head_swing, hair_swing        secondary lag
--   larm_swing, rarm_swing        raised and flailing arms while held
--   lleg_swing, rleg_swing        dangling legs with an alternating kick
--   eyes_expr, eyes_happy,        expressions: wide eyes, happy ^ ^ eyes,
--   eyes_dizzy, eyes_squint,      dizzy x x eyes, hurt > < eyes, teary T T
--   eyes_tt, mouth_open,          eyes, open "o" / smile / wavy / pout mouth,
--   mouth_smile, mouth_wavy,      tongue, bigger blush, floating zzz,
--   mouth_sad, tongue_expr,       two trembling tears
--   blush_expr, zzz_expr,
--   tears_expr

local FEET_X = 157.5
local FEET_Y = 262.0
local BODY_X = 157.5
local BODY_Y = 160.0
local BODY_RX = 90.0
local BODY_RY = 120.0

local DRAG_START = 6.0
local SOFT_KNEE = 60.0
local SOFT_LIMIT = 120.0

-- position spring: stiff while following the pointer, underdamped on release
local K_HELD = 1500.0
local C_HELD = 64.0
local K_FREE = 360.0
local C_FREE = 10.5

-- throw at the frame: a fast release (judged by the POINTER's speed, not the
-- lagging body spring) glides ballistically into the artboard edge (the body
-- ellipse touches the 320x320 frame at these displacements), bounces off with
-- restitution and pulls hurt then teary faces
local FLING_SPEED = 850.0
local THROW_TRANSFER = 0.5 -- how much of the pointer's speed the throw keeps
local THROW_MAX = 2400.0
local THROW_FRESH = 0.12 -- pointer samples older than this are a stopped finger
local RESTITUTION = 0.55
local WALL_SNAP = 26.0
local FLING_MAX_TIME = 0.6
local WALL_X_MIN = -67.5
local WALL_X_MAX = 72.5
local WALL_Y_MIN = -40.0
local WALL_Y_MAX = 40.0

-- swing about the grab point, driven by horizontal speed
local K_SWING = 130.0
local C_SWING = 5.0
local SWING_GAIN = 0.001
local SWING_MAX = 0.62

-- squash and stretch: stretched by speed while held, jellied by the landing
local K_SQUASH = 240.0
local C_SQUASH = 10.0
local STRETCH_GAIN = 0.00034
local STRETCH_MAX = 0.18

-- expressions: a grab stretches it awake, pulling far out makes it dizzy,
-- a quick tap sticks the tongue out, being left alone makes it doze off,
-- a hard throw into the frame hurts (><) then turns teary (T T)
local PICKUP_STRETCH = 0.35
local DIZZY_DIST = 68.0
local CHEEKY_TIME = 0.7
local SLEEPY_AFTER = 12.0
local ZZZ_BASE_Y = -94.0
local HURT_HOLD = 0.55
local SAD_TIME = 1.15
local TEARS_BASE_Y = -26.0

-- opening "Expression Tour" handoff: the keyed tour (590 frames ≈ 9.83s)
-- owns the expression overlays until it ends or the first touch cuts it short
local TOUR_TIME = 10.0

local MIN_SCALE = 0.001

type Driver = {
    t: number,
    context: Context?,
    artboard: ArtboardView?,
    vm: ViewModel?,
    tap: PropertyTrigger?,
    held: Property<boolean>?,
    -- driven wrapper nodes
    dragRoot: NodeData?,
    swing: NodeData?,
    squash: NodeData?,
    head: NodeData?,
    lArm: NodeData?,
    rArm: NodeData?,
    lLeg: NodeData?,
    rLeg: NodeData?,
    hair: NodeData?,
    eyes: NodeData?,
    eyesHappy: NodeData?,
    eyesDizzy: NodeData?,
    eyesSquint: NodeData?,
    eyesTT: NodeData?,
    mouthOpen: NodeData?,
    mouthSmile: NodeData?,
    mouthWavy: NodeData?,
    mouthSad: NodeData?,
    tongueNode: NodeData?,
    blush: NodeData?,
    zzz: NodeData?,
    tears: NodeData?,
    -- drag state
    phase: number, -- 0 idle, 1 pressed, 2 dragging
    springing: boolean,
    flinging: boolean, -- released fast: glide until the artboard wall, then bounce
    flingT: number,
    tapped: boolean,
    approaching: boolean,
    landed: boolean,
    pointerId: number,
    downX: number,
    downY: number,
    lastPX: number, -- last pointer sample, for throw-velocity tracking
    lastPY: number,
    lastPT: number,
    ptrVelX: number, -- smoothed pointer velocity (the throw source)
    ptrVelY: number,
    grabX: number, -- the grabbed point, in home (artboard) coordinates
    grabY: number,
    targetX: number,
    targetY: number,
    posX: number, -- body displacement from home
    posY: number,
    velX: number,
    velY: number,
    angle: number, -- swing about the grab point
    angVel: number,
    sq: number, -- squash / stretch offset (scaleY = 1 + sq)
    sqVel: number,
    -- smoothed expression blends
    surprise: number,
    happy: number,
    happyUntil: number,
    dizzy: number, -- held far from home: x x eyes and wavy mouth
    hurt: number, -- wall impact: > < eyes and wavy mouth
    hurtUntil: number,
    sad: number, -- after the hurt: T T eyes, pout and tears
    sadUntil: number,
    cheeky: number, -- tongue out shortly after a tap
    cheekyUntil: number,
    sleepy: number, -- left alone: droopy eyes and floating zzz
    lastTouch: number,
    tourUntil: number, -- while t < this, expression overlays belong to the tour timeline
}

local function clamp(v: number, lo: number, hi: number): number
    if v < lo then
        return lo
    end
    if v > hi then
        return hi
    end
    return v
end

local function find(ab: ArtboardView?, name: string): NodeData?
    if ab == nil then
        return nil
    end
    return ab:node(name)
end

local function bindNodes(self: Driver)
    local ab = self.artboard
    if ab == nil then
        return
    end
    self.dragRoot = find(ab, 'drag_root')
    self.swing = find(ab, 'swing')
    self.squash = find(ab, 'squash')
    self.head = find(ab, 'head_swing')
    self.lArm = find(ab, 'larm_swing')
    self.rArm = find(ab, 'rarm_swing')
    self.lLeg = find(ab, 'lleg_swing')
    self.rLeg = find(ab, 'rleg_swing')
    self.hair = find(ab, 'hair_swing')
    self.eyes = find(ab, 'eyes_expr')
    self.eyesHappy = find(ab, 'eyes_happy')
    self.eyesDizzy = find(ab, 'eyes_dizzy')
    self.eyesSquint = find(ab, 'eyes_squint')
    self.eyesTT = find(ab, 'eyes_tt')
    self.mouthOpen = find(ab, 'mouth_open')
    self.mouthSmile = find(ab, 'mouth_smile')
    self.mouthWavy = find(ab, 'mouth_wavy')
    self.mouthSad = find(ab, 'mouth_sad')
    self.tongueNode = find(ab, 'tongue_expr')
    self.blush = find(ab, 'blush_expr')
    self.zzz = find(ab, 'zzz_expr')
    self.tears = find(ab, 'tears_expr')
end

local function bindVm(self: Driver)
    local vm = self.vm
    if vm == nil then
        return
    end
    if self.tap == nil then
        self.tap = vm:getTrigger('Tap')
    end
    if self.held == nil then
        self.held = vm:getBoolean('held')
    end
end

-- Soft radial limit on how far the body can be pulled from home.
local function soften(x: number, y: number): (number, number)
    local d = math.sqrt(x * x + y * y)
    if d <= SOFT_KNEE then
        return x, y
    end
    local over = d - SOFT_KNEE
    local span = SOFT_LIMIT - SOFT_KNEE
    local limited = SOFT_KNEE + span * (over / (over + span))
    local s = limited / d
    return x * s, y * s
end

local function hitBody(self: Driver, px: number, py: number): boolean
    local dx = (px - (BODY_X + self.posX)) / BODY_RX
    local dy = (py - (BODY_Y + self.posY)) / BODY_RY
    return dx * dx + dy * dy <= 1.0
end

-- a fling just hit the artboard edge: bounce into the spring-home, squish the
-- body and start the hurt >< -> teary T T face sequence (no happy landing)
local function wallImpact(self: Driver, speed: number)
    self.flinging = false
    self.springing = true
    self.landed = false
    self.approaching = false
    self.tapped = false
    self.happyUntil = 0.0
    self.sqVel -= clamp(speed * 0.0062, 0.35, 3.2)
    self.hurtUntil = self.t + HURT_HOLD
    self.sadUntil = self.hurtUntil + SAD_TIME
    self.lastTouch = self.t
end

-- wall check for the ballistic glide: reflect the outward velocity off the
-- artboard edge with restitution (snapping tiny overshoots for a crisp bonk)
local function stepWalls(self: Driver)
    local speed = math.sqrt(self.velX * self.velX + self.velY * self.velY)
    local hit = false
    if self.posX < WALL_X_MIN then
        if self.velX < 0.0 then
            if WALL_X_MIN - self.posX <= WALL_SNAP then
                self.posX = WALL_X_MIN
            end
            self.velX = -self.velX * RESTITUTION
            hit = true
        end
    elseif self.posX > WALL_X_MAX then
        if self.velX > 0.0 then
            if self.posX - WALL_X_MAX <= WALL_SNAP then
                self.posX = WALL_X_MAX
            end
            self.velX = -self.velX * RESTITUTION
            hit = true
        end
    end
    if self.posY < WALL_Y_MIN then
        if self.velY < 0.0 then
            if WALL_Y_MIN - self.posY <= WALL_SNAP then
                self.posY = WALL_Y_MIN
            end
            self.velY = -self.velY * RESTITUTION
            hit = true
        end
    elseif self.posY > WALL_Y_MAX then
        if self.velY > 0.0 then
            if self.posY - WALL_Y_MAX <= WALL_SNAP then
                self.posY = WALL_Y_MAX
            end
            self.velY = -self.velY * RESTITUTION
            hit = true
        end
    end
    if hit then
        wallImpact(self, speed)
    elseif self.flingT >= FLING_MAX_TIME then
        -- no wall reached (paranoia guard): hand the motion to the home spring
        self.flinging = false
        self.springing = true
        self.landed = false
        self.approaching = false
    end
end

local function step(self: Driver, h: number)
    local held = self.phase == 2
    if self.flinging and not held then
        -- ballistic glide: the throw's momentum carries it into the frame
        self.posX += self.velX * h
        self.posY += self.velY * h
        self.flingT += h
        stepWalls(self)
    else
        local k = if held then K_HELD else K_FREE
        local c = if held then C_HELD else C_FREE
        local ax = -k * (self.posX - self.targetX) - c * self.velX
        local ay = -k * (self.posY - self.targetY) - c * self.velY
        self.velX += ax * h
        self.velY += ay * h
        self.posX += self.velX * h
        self.posY += self.velY * h
    end

    local wantAngle = clamp(self.velX * SWING_GAIN, -SWING_MAX, SWING_MAX)
    local angAcc = -K_SWING * (self.angle - wantAngle) - C_SWING * self.angVel
    self.angVel += angAcc * h
    self.angle += self.angVel * h

    local speed = math.sqrt(self.velX * self.velX + self.velY * self.velY)
    local wantSq = if held then clamp(speed * STRETCH_GAIN, 0.0, STRETCH_MAX) else 0.0
    local sqAcc = -K_SQUASH * (self.sq - wantSq) - C_SQUASH * self.sqVel
    self.sqVel += sqAcc * h
    self.sq += self.sqVel * h

    if self.springing and not held and not self.landed then
        local approach = self.posX * self.velX + self.posY * self.velY
        if approach < -1.0 then
            self.approaching = true
        elseif self.approaching and approach >= 0.0 then
            self.landed = true
            self.sqVel -= clamp(speed * 0.0056, 0.0, 2.6)
        end
    end
end

local function settle(self: Driver)
    if math.abs(self.posX) < 0.25
        and math.abs(self.posY) < 0.25
        and math.abs(self.velX) < 3.0
        and math.abs(self.velY) < 3.0
        and math.abs(self.angle) < 0.004
        and math.abs(self.angVel) < 0.03
        and math.abs(self.sq) < 0.006
        and math.abs(self.sqVel) < 0.08 then
        self.posX = 0.0
        self.posY = 0.0
        self.velX = 0.0
        self.velY = 0.0
        self.angle = 0.0
        self.angVel = 0.0
        self.sq = 0.0
        self.sqVel = 0.0
        self.landed = false
        self.approaching = false
        self.springing = false
        self.flinging = false
        self.tapped = false
    end
end

local function blendFaces(self: Driver, dt: number)
    local held = self.phase == 2
    local dist = math.sqrt(self.targetX * self.targetX + self.targetY * self.targetY)
    local wantSurprise = if held then 1.0 else 0.0
    local wantDizzy = if held and dist >= DIZZY_DIST then 1.0 else 0.0
    local wantHurt = if self.t < self.hurtUntil then 1.0 else 0.0
    local wantSad = if self.t >= self.hurtUntil and self.t < self.sadUntil then 1.0 else 0.0
    local wantHappy = if self.t < self.happyUntil then 1.0 else 0.0
    local wantCheeky = if self.t < self.cheekyUntil then 1.0 else 0.0
    local dozing = not held and not self.springing and not self.flinging
    local wantSleepy = if dozing and self.t - self.lastTouch > SLEEPY_AFTER then 1.0 else 0.0
    local rateS = if wantSurprise > self.surprise then 20.0 else 12.0
    self.surprise += (wantSurprise - self.surprise) * (1.0 - math.exp(-rateS * dt))
    local rateH = if wantHappy > self.happy then 18.0 else 7.0
    self.happy += (wantHappy - self.happy) * (1.0 - math.exp(-rateH * dt))
    local rateD = if wantDizzy > self.dizzy then 14.0 else 8.0
    self.dizzy += (wantDizzy - self.dizzy) * (1.0 - math.exp(-rateD * dt))
    local rateU = if wantHurt > self.hurt then 30.0 else 10.0
    self.hurt += (wantHurt - self.hurt) * (1.0 - math.exp(-rateU * dt))
    local rateA = if wantSad > self.sad then 14.0 else 6.0
    self.sad += (wantSad - self.sad) * (1.0 - math.exp(-rateA * dt))
    local rateC = if wantCheeky > self.cheeky then 22.0 else 14.0
    self.cheeky += (wantCheeky - self.cheeky) * (1.0 - math.exp(-rateC * dt))
    local rateL = if wantSleepy > self.sleepy then 1.1 else 5.0
    self.sleepy += (wantSleepy - self.sleepy) * (1.0 - math.exp(-rateL * dt))
end

local function apply(self: Driver)
    local held = self.phase == 2
    local s = self.surprise
    local hp = self.happy
    local dz = self.dizzy
    local hu = self.hurt
    local sd = self.sad
    local ck = self.cheeky
    local sl = self.sleepy

    local dr = self.dragRoot
    if dr ~= nil then
        dr.x = self.grabX + self.posX
        dr.y = self.grabY + self.posY
    end
    local sw = self.swing
    if sw ~= nil then
        sw.rotation = self.angle
    end
    local sq = self.squash
    if sq ~= nil then
        sq.x = FEET_X - self.grabX
        sq.y = FEET_Y - self.grabY
        sq.scaleX = clamp(1.0 - self.sq * 0.55, 0.75, 1.3)
        sq.scaleY = clamp(1.0 + self.sq, 0.6, 1.35)
    end

    local head = self.head
    if head ~= nil then
        head.rotation = clamp(-self.angle * 0.35 + 0.12 * sl + 0.10 * sd + 0.05 * math.sin(self.t * 14.0) * dz, -0.34, 0.34)
    end
    local hair = self.hair
    if hair ~= nil then
        hair.rotation = clamp(-self.angVel * 0.06 - self.angle * 0.1, -0.14, 0.14)
    end

    local kick = math.sin(self.t * 12.0) * s
    local trail = clamp(self.velX * 0.0018, -0.9, 0.9) * s
    local lLeg = self.lLeg
    if lLeg ~= nil then
        lLeg.rotation = trail + kick * 0.22
    end
    local rLeg = self.rLeg
    if rLeg ~= nil then
        rLeg.rotation = trail - kick * 0.22
    end
    local flail = math.sin(self.t * 13.0) * 0.14 * s
    local lArm = self.lArm
    if lArm ~= nil then
        lArm.rotation = -1.0 * s + flail
    end
    local rArm = self.rArm
    if rArm ~= nil then
        rArm.rotation = 1.0 * s - flail
    end

    -- during the opening tour the keyed timeline owns the expression overlays
    -- (both sides writing would fight, last writer wins); skip until it ends
    if self.t < self.tourUntil then
        return
    end

    local eyes = self.eyes
    if eyes ~= nil then
        -- Eyes cut instantly between glyphs (no cross-fade): exactly one mode
        -- shows per frame, priority tt > hurt > dizzy > happy > normal. The
        -- sleepy droop stays a slow drowse (part of the approved zzz look).
        local far = math.sqrt(self.targetX * self.targetX + self.targetY * self.targetY)
        local wantDizzyNow = held and far >= DIZZY_DIST
        local wantHurtNow = self.t < self.hurtUntil
        local wantSadNow = self.t >= self.hurtUntil and self.t < self.sadUntil
        local wantHappyNow = self.t < self.happyUntil
        local wantCheekyNow = self.t < self.cheekyUntil
        local showTT = wantSadNow
        local showSquint = wantHurtNow and not showTT
        local showDizzy = wantDizzyNow and not (showSquint or showTT)
        local showHappy = (wantHappyNow or wantCheekyNow) and not (showDizzy or showSquint or showTT)
        local eyesHidden = showTT or showSquint or showDizzy or showHappy
        local k = if eyesHidden then MIN_SCALE elseif held then 1.25 else 1.0
        eyes.scaleX = k
        eyes.scaleY = k * (1.0 - 0.55 * sl)
        local eyesHappy = self.eyesHappy
        if eyesHappy ~= nil then
            local bounce = if showHappy then 1.0 + 0.05 * math.sin(self.t * 9.0) else 1.0
            eyesHappy.scaleX = if showHappy then 1.0 else MIN_SCALE
            eyesHappy.scaleY = (if showHappy then 1.0 else MIN_SCALE) * bounce
        end
        local eyesDizzy = self.eyesDizzy
        if eyesDizzy ~= nil then
            local kD = if showDizzy then 1.0 else MIN_SCALE
            eyesDizzy.scaleX = kD
            eyesDizzy.scaleY = kD
            -- a slow swim about the face centre keeps the x x alive
            eyesDizzy.rotation = if showDizzy then 0.06 * math.sin(self.t * 8.0) else 0.0
        end
        local eyesSquint = self.eyesSquint
        if eyesSquint ~= nil then
            local kS = if showSquint then 1.0 else MIN_SCALE
            eyesSquint.scaleX = kS
            eyesSquint.scaleY = kS
            -- impact rattle while the hurt window lasts
            eyesSquint.x = if showSquint then 1.1 * math.sin(self.t * 34.0) else 0.0
        end
        local eyesTT = self.eyesTT
        if eyesTT ~= nil then
            local kT = if showTT then 1.0 else MIN_SCALE
            -- a tiny sob tremble squashes the T T vertically
            eyesTT.scaleX = kT
            eyesTT.scaleY = kT * (if showTT then 1.0 + 0.04 * math.sin(self.t * 22.0) else 1.0)
        end
    end
    local mouthOpen = self.mouthOpen
    if mouthOpen ~= nil then
        local k = clamp(s * (1.0 - hp) * (1.0 - dz), MIN_SCALE, 1.2)
        mouthOpen.scaleX = k
        mouthOpen.scaleY = k
    end
    local mouthSmile = self.mouthSmile
    if mouthSmile ~= nil then
        local k = clamp((hp + 0.8 * ck * (1.0 - sl)) * (1.0 - sl * 0.6), MIN_SCALE, 1.15)
        mouthSmile.scaleX = k
        mouthSmile.scaleY = k
    end
    local mouthWavy = self.mouthWavy
    if mouthWavy ~= nil then
        local k = clamp((dz + hu) * (1.0 - hp), MIN_SCALE, 1.1)
        mouthWavy.scaleX = k
        mouthWavy.scaleY = k
    end
    local mouthSad = self.mouthSad
    if mouthSad ~= nil then
        local k = clamp(sd, MIN_SCALE, 1.0)
        mouthSad.scaleX = k
        mouthSad.scaleY = k
    end
    local tongueNode = self.tongueNode
    if tongueNode ~= nil then
        local k = clamp(ck * (1.0 - dz) * (1.0 - sl), MIN_SCALE, 1.1)
        tongueNode.scaleX = k
        tongueNode.scaleY = k
        tongueNode.rotation = 0.18 * math.sin(self.t * 11.0) * ck
    end
    local blush = self.blush
    if blush ~= nil then
        local k = 1.0 + 0.35 * math.max(hp, s * 0.5) + 0.12 * ck
        blush.scaleX = k
        blush.scaleY = k
    end
    local zzz = self.zzz
    if zzz ~= nil then
        local k = clamp(sl, MIN_SCALE, 1.0)
        zzz.scaleX = k
        zzz.scaleY = k
        zzz.y = ZZZ_BASE_Y - 5.0 * (0.5 + 0.5 * math.sin(self.t * 2.2))
    end
    local tears = self.tears
    if tears ~= nil then
        local k = clamp(sd, MIN_SCALE, 1.0)
        tears.scaleX = k
        tears.scaleY = k
        tears.y = TEARS_BASE_Y + (1.5 + 1.5 * math.sin(self.t * 7.0)) * sd
    end
end

local function syncHeld(self: Driver)
    local prop = self.held
    if prop == nil then
        return
    end
    local want = self.phase == 2 or (self.springing and not self.tapped)
    if prop.value ~= want then
        prop.value = want
    end
end

local function pointerDown(self: Driver, event: PointerEvent)
    if self.phase ~= 0 then
        return
    end
    local px = event.position.x
    local py = event.position.y
    if not hitBody(self, px, py) then
        return
    end
    self.pointerId = event.id
    self.downX = px
    self.downY = py
    self.lastPX = px
    self.lastPY = py
    self.lastPT = self.t
    self.ptrVelX = 0.0
    self.ptrVelY = 0.0
    -- grabbing it out of a throw catches it mid-air: hand the glide back to
    -- the home spring so it drifts in instead of freezing at the wall
    if self.flinging then
        self.flinging = false
        self.springing = true
    end
    self.phase = 1
    self.tapped = false
    self.lastTouch = self.t
    -- any touch ends the opening show; faces answer immediately from here on
    self.tourUntil = 0.0
    event:hit()
end

local function pointerMove(self: Driver, event: PointerEvent)
    if self.phase == 1 then
        if event.id ~= self.pointerId then
            return
        end
        local dx = event.position.x - self.downX
        local dy = event.position.y - self.downY
        if dx * dx + dy * dy >= DRAG_START * DRAG_START then
            self.phase = 2
            self.springing = false
            self.tapped = false
            self.landed = false
            self.approaching = false
            self.happyUntil = 0.0
            self.sqVel += PICKUP_STRETCH
            self.lastTouch = self.t
            self.grabX = self.downX - self.posX
            self.grabY = self.downY - self.posY
        end
    end
    if self.phase == 2 and event.id == self.pointerId then
        -- track the pointer's own speed: a throw is judged by how fast the
        -- finger was moving, not by the body spring that lags far behind it
        local pdt = self.t - self.lastPT
        if pdt > 0.25 then
            self.ptrVelX = 0.0
            self.ptrVelY = 0.0
        elseif pdt > 0.0 then
            local pvx = (event.position.x - self.lastPX) / pdt
            local pvy = (event.position.y - self.lastPY) / pdt
            local a = 1.0 - math.exp(-pdt / 0.03)
            self.ptrVelX += (pvx - self.ptrVelX) * a
            self.ptrVelY += (pvy - self.ptrVelY) * a
        end
        self.lastPX = event.position.x
        self.lastPY = event.position.y
        self.lastPT = self.t
        local tx = event.position.x - self.grabX
        local ty = event.position.y - self.grabY
        self.targetX, self.targetY = soften(tx, ty)
        event:hit()
    end
end

local function pointerUp(self: Driver, event: PointerEvent)
    if event.id ~= self.pointerId then
        return
    end
    if self.phase == 1 then
        -- a press that never travelled is a tap: let the machine play Cheer
        self.phase = 0
        if self.springing then
            self.tapped = true
        end
        self.cheekyUntil = self.t + CHEEKY_TIME
        self.lastTouch = self.t
        local tap = self.tap
        if tap ~= nil then
            tap:fire()
        end
        event:hit()
    elseif self.phase == 2 then
        self.phase = 0
        self.tapped = false
        -- the throw reads the pointer's speed; a stale sample means the
        -- finger had already stopped, so that is a plain let-go
        local speed = 0.0
        if self.t - self.lastPT <= THROW_FRESH then
            speed = math.sqrt(self.ptrVelX * self.ptrVelX + self.ptrVelY * self.ptrVelY)
        end
        if speed >= FLING_SPEED then
            -- a hard throw: carry a share of the pointer's momentum into a
            -- ballistic glide into the artboard edge, bounce there
            -- (hurt >< -> teary T T), then spring home
            local keep = clamp(speed * THROW_TRANSFER, FLING_SPEED, THROW_MAX)
            self.velX = self.ptrVelX / speed * keep
            self.velY = self.ptrVelY / speed * keep
            self.flinging = true
            self.flingT = 0.0
            self.springing = false
            self.landed = false
            self.approaching = false
            self.happyUntil = 0.0
        else
            self.flinging = false
            self.springing = true
            self.landed = false
            self.approaching = false
            self.happyUntil = self.t + 1.25
        end
        self.targetX = 0.0
        self.targetY = 0.0
        self.lastTouch = self.t
        event:hit()
    end
end

local function init(self: Driver, context: Context): boolean
    self.context = context
    self.artboard = context:artboard()
    self.vm = context:viewModel()
    bindNodes(self)
    if self.vm ~= nil then
        bindVm(self)
    end
    return true
end

local function advance(self: Driver, seconds: number): boolean
    local dt = clamp(seconds, 0.0, 0.1)
    self.t += dt
    if self.artboard == nil and self.context ~= nil then
        self.artboard = self.context:artboard()
        bindNodes(self)
    end
    if self.vm == nil and self.context ~= nil then
        self.vm = self.context:viewModel()
    end
    if self.vm ~= nil and (self.tap == nil or self.held == nil) then
        bindVm(self)
    end
    if self.phase == 2 or self.springing or self.flinging then
        local substeps = math.max(1, math.ceil(dt / (1.0 / 240.0)))
        local h = dt / substeps
        for _ = 1, substeps do
            step(self, h)
        end
        if self.springing and self.phase ~= 2 then
            settle(self)
        end
    end
    blendFaces(self, dt)
    apply(self)
    syncHeld(self)
    return true
end

return function(context: Context): Layout<Driver>
    return {
        t = 0,
        context = context,
        artboard = nil,
        vm = nil,
        tap = nil,
        held = nil,
        dragRoot = nil,
        swing = nil,
        squash = nil,
        head = nil,
        lArm = nil,
        rArm = nil,
        lLeg = nil,
        rLeg = nil,
        hair = nil,
        eyes = nil,
        eyesHappy = nil,
        eyesDizzy = nil,
        eyesSquint = nil,
        eyesTT = nil,
        mouthOpen = nil,
        mouthSmile = nil,
        mouthWavy = nil,
        mouthSad = nil,
        tongueNode = nil,
        blush = nil,
        zzz = nil,
        tears = nil,
        phase = 0,
        springing = false,
        flinging = false,
        flingT = 0.0,
        tapped = false,
        approaching = false,
        landed = false,
        pointerId = -1,
        downX = 0.0,
        downY = 0.0,
        lastPX = 0.0,
        lastPY = 0.0,
        lastPT = 0.0,
        ptrVelX = 0.0,
        ptrVelY = 0.0,
        grabX = FEET_X,
        grabY = FEET_Y,
        targetX = 0.0,
        targetY = 0.0,
        posX = 0.0,
        posY = 0.0,
        velX = 0.0,
        velY = 0.0,
        angle = 0.0,
        angVel = 0.0,
        sq = 0.0,
        sqVel = 0.0,
        surprise = 0.0,
        happy = 0.0,
        happyUntil = 0.0,
        dizzy = 0.0,
        hurt = 0.0,
        hurtUntil = 0.0,
        sad = 0.0,
        sadUntil = 0.0,
        cheeky = 0.0,
        cheekyUntil = 0.0,
        sleepy = 0.0,
        lastTouch = 0.0,
        tourUntil = TOUR_TIME,
        init = init,
        advance = advance,
        pointerDown = pointerDown,
        pointerMove = pointerMove,
        pointerUp = pointerUp,
    }
end
