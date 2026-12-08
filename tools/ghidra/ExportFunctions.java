// Export the function metadata consumed by third_party/x86recomp/tools/recomp.py.
// Run by Ghidra headless with the destination CSV as the first script argument.
import java.io.BufferedWriter;
import java.io.FileWriter;
import java.io.IOException;

import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;

public class ExportFunctions extends GhidraScript {
    @Override
    protected void run() throws Exception {
        String[] args = getScriptArgs();
        if (args.length != 1) {
            throw new IllegalArgumentException("Usage: ExportFunctions.java <output.csv>");
        }

        try (BufferedWriter out = new BufferedWriter(new FileWriter(args[0]))) {
            out.write("address,size,thunk\n");
            FunctionIterator functions = currentProgram.getFunctionManager().getFunctions(true);
            while (functions.hasNext() && !monitor.isCancelled()) {
                Function function = functions.next();
                out.write(String.format("%x,%d,%s%n",
                    function.getEntryPoint().getOffset(),
                    function.getBody().getNumAddresses(),
                    Boolean.toString(function.isThunk())));
            }
        } catch (IOException e) {
            printerr("Could not write function CSV: " + e.getMessage());
            throw e;
        }
    }
}
