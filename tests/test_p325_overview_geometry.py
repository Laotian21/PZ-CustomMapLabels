"""Static geometry guards for the responsive unified marker overview."""
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "src/CustomMapLabels_Packs/42/media/lua/client/CML_UnifiedMarkersUI.lua").read_text("ascii")


class OverviewGeometryTests(unittest.TestCase):
    def test_overview_uses_wrapped_measured_filter_rows(self):
        self.assertIn("local function placeRow(specs,startY,height)", SOURCE)
        self.assertIn("Layout.measureTextWidth(font,spec.label)", SOURCE)
        self.assertIn("spec.width=math.min(natural,contentW)", SOURCE)
        self.assertIn("rowW+gap+natural>contentW", SOURCE)
        self.assertIn("x=x+spec.width+gap", SOURCE)

    def test_overview_is_four_source_and_has_two_line_rows(self):
        self.assertNotIn("CML_MyLabels", SOURCE)
        self.assertNotIn("source=\"personal\"", SOURCE)
        self.assertIn(
            "local sourceLabels={canvas=\"Canvas\",vanilla_note=\"VanillaNote\",vanilla_icon=\"VanillaIcon\",pack=\"Pack\"}",
            SOURCE,
        )
        self.assertIn("local coord=(row.x and row.y)", SOURCE)
        self.assertIn("local extra=row.layerId or row.layerID or row.packId or row.regionId", SOURCE)
        self.assertIn("rowLabel(row),row", SOURCE)
