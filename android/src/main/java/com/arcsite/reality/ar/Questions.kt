package com.arcsite.reality.ar

import android.content.Context
import android.view.View
import com.arcsite.reality.ar.Dialogs.Button
import com.arcsite.reality.ar.Dialogs.Role

/** What the AR screen asks before it does something, in the words of iOS. */
object Questions {
    private const val FINISH = "Finish AR Session"
    private const val GATES_TOO_WIDE = "Some gates are too wide"

    /** Points at the [close] button if there is one. */
    fun discard(context: Context, close: View?, discard: () -> Unit) = Dialogs.sheet(
        context, "Do you want to discard all scans and exit?", "Data of all scans will be deleted; You cannot undo this action.",
        Button("Discard", Role.DESTRUCTIVE, discard), Button("No", Role.CANCEL), anchor = close,
    )

    fun finish(context: Context, finish: () -> Unit) = Dialogs.alert(
        context, FINISH, "Finishing will discard this AR scene. Take any needed screenshots first.",
        Button("Cancel", Role.CANCEL), Button("Finish", Role.DESTRUCTIVE, finish),
    )

    fun finishWithSinglePost(context: Context, finish: () -> Unit) = Dialogs.alert(
        context, FINISH, "A fence run requires at least 2 posts. The single open post won't be included when finishing.",
        Button("Cancel", Role.CANCEL), Button("Finish", action = finish),
    )

    fun restyleWithoutGates(context: Context, cancel: () -> Unit, go: () -> Unit) =
        removeGates(context, "This style has no gates", "Continuing will remove the gates from the AR scene.", cancel, go)

    fun restyleTooWide(context: Context, cancel: () -> Unit, go: () -> Unit) = removeGates(
        context, GATES_TOO_WIDE,
        "The new gate width is wider than one or more fence sections that already contain a gate. " +
            "Continuing will remove those gates from the AR scene.",
        cancel, go,
    )

    fun moveTooClose(context: Context, cancel: () -> Unit, go: () -> Unit) = removeGates(
        context, GATES_TOO_WIDE,
        "Moving this post leaves too little room for one or more gates on the connected sections. " +
            "Continuing will remove those gates from the AR scene.",
        cancel, go,
    )

    private fun removeGates(context: Context, title: String, message: String, cancel: () -> Unit, go: () -> Unit) =
        Dialogs.alert(context, title, message, Button("Cancel", Role.CANCEL, cancel), Button("Continue", Role.DESTRUCTIVE, go))
}
