"""Model parameters, also exported to the JSON the app reads.

Times in seconds and angles in degrees, unless stated otherwise.
"""

# Watch
FS = 50.0                             # Hz, everything is resampled here
AXIS_SECONDS = 20.0                   # first s used to find the wrist axis
SYNC_MAX_LAG = 8.0                    # s, maximum clock offset between Watch and PC

# Filters
SLOW_HZ = 1.0                         # Hz, slow steering for localization
CORNER_HZ = 5.0                       # Hz, steering inside the corner

# Track template
TEMPLATE_RESOLUTION = 0.1             # s between two template points
CORNER_ON = 0.20                      # a corner starts above 20% of the typical steering
CORNER_OFF = 0.12                     # and ends below 12%
CORNER_GAP = 0.5                      # s, stretches closer than this are the same corner

# Localization
# Every STEP seconds, CONTEXT seconds of steering are compared with the track template
LOC_FS = 10.0                         # Hz
CONTEXT = 12.0                        # s of steering before and after to compare with the template
STEP = 0.5                            # s between two position estimates
LAP_SEARCH = (0.6, 1.4)               # lap duration relative to the template
MIN_SIMILARITY = 0.6                  # below this the stretch is not recognized
MIN_RUN = 20.0                        # s, minimum duration of a recognized stretch
MAX_GAP = 3.0                         # s, maximum gap inside a corner
# After a crash the position can't jump ahead faster than full pace, nor go back
MAX_PACE = 0.05                       # at most 5% faster than the typical lap
LOC_TOLERANCE = 8.0                   # s, position noise

# Corners
MIDDLE = (0.2, 0.8)                   # mid-corner, from 20% to 80%
CORNER_MARGIN = 1.0                   # s before and after the corner
PROFILE_POINTS = 80                   # points in the steering profile

# Ground truth (ACC)
MIN_SPEED = 40.0                      # km/h, below this the slip angle is meaningless
REAR_GRIP_LIMIT = 4.5                 # degrees, rear grip limit

# Score
# Each phenomenon has a zone that costs nothing, then the corner is worth exp(-((degrees - zone) / scale)^2)
UNDERSTEER_DEADZONE = 1.0             # degrees of understeer that cost nothing
UNDERSTEER_SCALE = 2.0                # degrees
OVERSTEER_DEADZONE = 3.0              # degrees of oversteer that cost nothing
OVERSTEER_SCALE = 2.0                 # degrees
NOTICEABLE = 0.25                     # outlined square
TOO_MUCH = 0.5                        # filled square

# Calibration at the start: wheel straight, quarter turn right, quarter turn left
CALIBRATION_TARGET = 90.0             # degrees of steering wheel in the right and left poses
CALIBRATION_HOLD = 1.5                # s with the wrist still for each pose
CALIBRATION_GAIN_RANGE = (0.7, 1.3)   # outside this range the calibration is ignored
# Sessions recorded without the calibrationPhase column: the poses are searched in the signal
CALIBRATION_WINDOW = 16.0             # first s in which to look for them
CALIBRATION_STILL = 0.3               # rad/s, below this the wrist is still (as on the Watch)
CALIBRATION_MIN_STILL = 0.8           # minimum s of still wrist for a pose
CALIBRATION_MIN_TURN = 40.0           # minimum degrees between straight and side pose
REFERENCE_STEER_RATIO = 15            # steering ratio of the training set
