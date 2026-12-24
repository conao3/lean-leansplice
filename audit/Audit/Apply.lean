import Leanassay
import Model.Diff

namespace Audit.Apply

open Leansplice.Internal

/-- A line can follow no lines. -/
theorem canAppend_nil : canAppend #[] = true := rfl

end Audit.Apply

#assay Leansplice.Internal.canAppend using
  Audit.Apply.canAppend_nil Leansplice.Internal.canAppend_snoc

#assay Leansplice.Internal.applyEdit Leansplice.Internal.applyHunk using
  Model.anyPairs_ok Model.shiftedPairs_ok
