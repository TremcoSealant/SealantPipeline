/**
 * @description SSN-329: After standard Lead conversion, links the Tremco Project selected on
 * Lead.Tremco_Project__c (filling only its blank mapped fields) or creates a new project from the
 * lead's project fields when no project was selected.
 */
public with sharing class Tremco_LeadTriggerHandler extends Tremco_TriggerHandler {

    // ICF leads already get a project from the LeadConvertedProject_ICF flow.
    @TestVisible
    private static final String ICF_PRODUCT_TYPE = 'ICF';

    private static final Map<Schema.SObjectField, Schema.SObjectField> PROJECT_FIELD_BY_LEAD_FIELD =
        new Map<Schema.SObjectField, Schema.SObjectField>{
            Lead.Project_Address__c => Tremco_Project__c.Project_Street__c,
            Lead.Project_City__c => Tremco_Project__c.Project_City__c,
            Lead.Project_Province_State__c => Tremco_Project__c.Project_State_Province__c,
            Lead.Project_Postal_Zip_Code__c => Tremco_Project__c.Project_Zip_Postal_Code__c,
            Lead.Project_Country__c => Tremco_Project__c.Project_Country__c,
            Lead.UTM_Campaign__c => Tremco_Project__c.UTM_Campaign__c,
            Lead.UTM_Content__c => Tremco_Project__c.UTM_Content__c,
            Lead.UTM_Source__c => Tremco_Project__c.UTM_Source__c,
            Lead.UTM_Medium__c => Tremco_Project__c.UTM_Medium__c,
            Lead.UTM_Term__c => Tremco_Project__c.UTM_Term__c
        };

    /**
     * @description Handles leads converted in this update.
     */
    protected override void afterUpdate() {
        linkProjectsToConvertedLeads((List<Lead>) Trigger.new, (Map<Id, Lead>) Trigger.oldMap);
    }

    /**
     * @description Routes newly converted leads to the existing-project or new-project path.
     * @param leads Trigger.new leads
     * @param oldLeadsById Trigger.oldMap leads
     */
    private static void linkProjectsToConvertedLeads(List<Lead> leads, Map<Id, Lead> oldLeadsById) {
        List<Lead> leadsNeedingNewProject = new List<Lead>();
        Map<Id, List<Lead>> leadsByExistingProjectId = new Map<Id, List<Lead>>();

        for (Lead leadRecord : leads) {
            Boolean justConverted = leadRecord.IsConverted && !oldLeadsById.get(leadRecord.Id).IsConverted;
            if (!justConverted || leadRecord.Product_Type__c == ICF_PRODUCT_TYPE) {
                continue;
            }

            if (leadRecord.Tremco_Project__c == null) {
                leadsNeedingNewProject.add(leadRecord);
            } else {
                if (!leadsByExistingProjectId.containsKey(leadRecord.Tremco_Project__c)) {
                    leadsByExistingProjectId.put(leadRecord.Tremco_Project__c, new List<Lead>());
                }
                leadsByExistingProjectId.get(leadRecord.Tremco_Project__c).add(leadRecord);
            }
        }

        if (!leadsByExistingProjectId.isEmpty()) {
            fillBlankFieldsOnExistingProjects(leadsByExistingProjectId);
        }
        if (!leadsNeedingNewProject.isEmpty()) {
            createProjects(leadsNeedingNewProject);
        }
    }

    /**
     * @description Copies lead values into selected projects only where the project field is blank.
     * @param leadsByProjectId Converted leads grouped by their selected project
     */
    private static void fillBlankFieldsOnExistingProjects(Map<Id, List<Lead>> leadsByProjectId) {
        List<Tremco_Project__c> projectsToUpdate = new List<Tremco_Project__c>();
        List<List<Lead>> leadsPerUpdatedProject = new List<List<Lead>>();

        for (Tremco_Project__c project : [
            SELECT Id, Account_Assigned__c, Project_Street__c, Project_City__c,
                Project_State_Province__c, Project_Zip_Postal_Code__c, Project_Country__c,
                UTM_Campaign__c, UTM_Content__c, UTM_Source__c, UTM_Medium__c, UTM_Term__c
            FROM Tremco_Project__c
            WHERE Id IN :leadsByProjectId.keySet()
        ]) {
            Boolean changed = false;
            for (Lead leadRecord : leadsByProjectId.get(project.Id)) {
                if (project.Account_Assigned__c == null && leadRecord.ConvertedAccountId != null) {
                    project.Account_Assigned__c = leadRecord.ConvertedAccountId;
                    changed = true;
                }
                for (Schema.SObjectField leadField : PROJECT_FIELD_BY_LEAD_FIELD.keySet()) {
                    Schema.SObjectField projectField = PROJECT_FIELD_BY_LEAD_FIELD.get(leadField);
                    Object leadValue = fitToField(leadRecord.get(leadField), projectField);
                    if (leadValue != null && String.isBlank((String) project.get(projectField))) {
                        project.put(projectField, leadValue);
                        changed = true;
                    }
                }
            }
            if (changed) {
                projectsToUpdate.add(project);
                leadsPerUpdatedProject.add(leadsByProjectId.get(project.Id));
            }
        }

        if (projectsToUpdate.isEmpty()) {
            return;
        }

        List<SObject> accessibleProjects = Security.stripInaccessible(AccessType.UPDATABLE, projectsToUpdate).getRecords();
        List<Database.SaveResult> results = Database.update(accessibleProjects, false);
        reportFailures(results, leadsPerUpdatedProject, 'Unable to update the selected Tremco Project: ');
    }

    /**
     * @description Creates a project per lead, mapped from the lead's project fields.
     * @param leads Converted leads without a selected project
     */
    private static void createProjects(List<Lead> leads) {
        List<Tremco_Project__c> newProjects = new List<Tremco_Project__c>();
        List<List<Lead>> leadsPerProject = new List<List<Lead>>();

        for (Lead leadRecord : leads) {
            String projectName = String.isNotBlank(leadRecord.Project_Name__c)
                ? leadRecord.Project_Name__c
                : leadRecord.Company + ' Project';

            Tremco_Project__c project = new Tremco_Project__c(
                Name = (String) fitToField(projectName, Tremco_Project__c.Name),
                Account_Assigned__c = leadRecord.ConvertedAccountId
            );
            // A converted lead can still reference a queue; only users can own projects here.
            if (leadRecord.OwnerId != null && leadRecord.OwnerId.getSObjectType() == User.SObjectType) {
                project.OwnerId = leadRecord.OwnerId;
            }
            for (Schema.SObjectField leadField : PROJECT_FIELD_BY_LEAD_FIELD.keySet()) {
                Object leadValue = fitToField(leadRecord.get(leadField), PROJECT_FIELD_BY_LEAD_FIELD.get(leadField));
                if (leadValue != null) {
                    project.put(PROJECT_FIELD_BY_LEAD_FIELD.get(leadField), leadValue);
                }
            }

            newProjects.add(project);
            leadsPerProject.add(new List<Lead>{ leadRecord });
        }

        List<SObject> accessibleProjects = Security.stripInaccessible(AccessType.CREATABLE, newProjects).getRecords();
        List<Database.SaveResult> results = Database.insert(accessibleProjects, false);
        reportFailures(results, leadsPerProject, 'Unable to create a Tremco Project: ');
    }

    /**
     * @description Blocks conversion of leads whose project save failed.
     * @param results DML results, index-aligned with leadsPerRecord
     * @param leadsPerRecord Leads tied to each saved project
     * @param messagePrefix Prefix for the user-facing error
     */
    @TestVisible
    private static void reportFailures(List<Database.SaveResult> results, List<List<Lead>> leadsPerRecord, String messagePrefix) {
        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) {
                continue;
            }
            String message = messagePrefix + results[i].getErrors()[0].getMessage();
            for (Lead leadRecord : leadsPerRecord[i]) {
                leadRecord.addError(message);
            }
        }
    }

    /**
     * @description Trims text and fits it to the target field's length; line breaks become commas.
     * @param value Source value
     * @param targetField Destination project field
     * @return Value safe to assign, or null when blank
     */
    private static Object fitToField(Object value, Schema.SObjectField targetField) {
        if (!(value instanceof String)) {
            return value;
        }
        String text = ((String) value).trim();
        if (String.isBlank(text)) {
            return null;
        }
        text = text.replaceAll('\\s*[\\r\\n]+\\s*', ', ');
        Integer maxLength = targetField.getDescribe().getLength();
        return (maxLength > 0 && text.length() > maxLength) ? text.left(maxLength).trim() : text;
    }
}