trigger Tremco_LeadTrigger on Lead (after update) {
    new Tremco_LeadTriggerHandler().run();
}